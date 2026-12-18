import base64
import json
from datetime import datetime, timezone
from pathlib import Path
from cryptography.fernet import Fernet
from flask import Blueprint, abort, current_app, g, jsonify, request
from sqlalchemy.exc import IntegrityError
from .models import db, Subscription, ProviderEvent, User, utcnow
from .security import fields, require_user, digest, sign_entitlement

billing = Blueprint("billing", __name__)


def seal(value):
    return (
        Fernet(current_app.config["DATA_ENCRYPTION_KEY"])
        .encrypt(value.encode())
        .decode()
    )


def unseal(value):
    return (
        Fernet(current_app.config["DATA_ENCRYPTION_KEY"])
        .decrypt(value.encode())
        .decode()
    )


def google_purchase(token):
    config = current_app.config
    if not config["GOOGLE_CREDENTIALS_FILE"] or not config["GOOGLE_PACKAGE_NAME"]:
        abort(503, description="Google billing awaits publisher configuration.")
    from google.oauth2.service_account import Credentials
    from google.auth.transport.requests import AuthorizedSession
    from urllib.parse import quote

    credentials = Credentials.from_service_account_file(
        config["GOOGLE_CREDENTIALS_FILE"],
        scopes=["https://www.googleapis.com/auth/androidpublisher"],
    )
    session = AuthorizedSession(credentials)
    package = quote(config["GOOGLE_PACKAGE_NAME"], safe="")
    response = session.get(
        f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{package}/purchases/subscriptionsv2/tokens/{quote(token, safe='')}",
        timeout=15,
    )
    if response.status_code != 200:
        abort(400, description="Purchase could not be verified.")
    data = response.json()
    items = [
        i
        for i in data.get("lineItems", [])
        if i.get("productId") == config["GOOGLE_PRODUCT_ID"]
    ]
    if not items:
        abort(400, description="Unrecognized subscription product.")
    expires = max(
        datetime.fromisoformat(i["expiryTime"].replace("Z", "+00:00")) for i in items
    )
    state = (
        "active"
        if data.get("subscriptionState")
        in (
            "SUBSCRIPTION_STATE_ACTIVE",
            "SUBSCRIPTION_STATE_IN_GRACE_PERIOD",
            "SUBSCRIPTION_STATE_CANCELED",
        )
        and expires > utcnow()
        else "expired"
    )
    owner = data.get("externalAccountIdentifiers", {}).get(
        "obfuscatedExternalAccountId"
    )
    return {
        "external_id": digest(token),
        "product_id": config["GOOGLE_PRODUCT_ID"],
        "expires_at": expires,
        "state": state,
        "owner": owner,
        "reference": token,
        "ack_pending": data.get("acknowledgementState")
        == "ACKNOWLEDGEMENT_STATE_PENDING",
        "session": session,
        "package": package,
    }


def apple_clients():
    c = current_app.config
    if not all(
        c[k]
        for k in [
            "APPLE_KEY_FILE",
            "APPLE_KEY_ID",
            "APPLE_ISSUER_ID",
            "APPLE_BUNDLE_ID",
            "APPLE_ROOT_CERTS",
        ]
    ):
        abort(503, description="Apple billing awaits publisher configuration.")
    from appstoreserverlibrary.api_client import AppStoreServerAPIClient
    from appstoreserverlibrary.signed_data_verifier import SignedDataVerifier
    from appstoreserverlibrary.models.Environment import Environment

    environment = Environment(c["APPLE_ENVIRONMENT"])
    roots = [
        Path(p.strip()).read_bytes()
        for p in c["APPLE_ROOT_CERTS"].split(",")
        if p.strip()
    ]
    verifier = SignedDataVerifier(
        roots,
        True,
        environment,
        c["APPLE_BUNDLE_ID"],
        int(c["APPLE_APP_ID"]) if c["APPLE_APP_ID"] else None,
    )
    client = AppStoreServerAPIClient(
        Path(c["APPLE_KEY_FILE"]).read_bytes(),
        c["APPLE_KEY_ID"],
        c["APPLE_ISSUER_ID"],
        c["APPLE_BUNDLE_ID"],
        environment,
    )
    return client, verifier


def apple_purchase(transaction_id):
    client, verifier = apple_clients()
    try:
        status = client.get_all_subscription_statuses(transaction_id)
        candidates = []
        for group in status.data or []:
            for last in group.lastTransactions or []:
                transaction = verifier.verify_and_decode_signed_transaction(
                    last.signedTransactionInfo
                )
                if transaction.productId != current_app.config["APPLE_PRODUCT_ID"]:
                    continue
                candidates.append(transaction)
        if not candidates:
            abort(400, description="Unrecognized subscription product.")
        tx = max(candidates, key=lambda t: t.expiresDate or 0)
        expiry = datetime.fromtimestamp((tx.expiresDate or 0) / 1000, timezone.utc)
        return {
            "external_id": digest(tx.originalTransactionId),
            "product_id": tx.productId,
            "expires_at": expiry,
            "state": "revoked"
            if tx.revocationDate
            else ("active" if expiry > utcnow() else "expired"),
            "owner": str(tx.appAccountToken) if tx.appAccountToken else None,
            "reference": tx.originalTransactionId,
        }
    except Exception as error:
        from werkzeug.exceptions import HTTPException

        if isinstance(error, HTTPException):
            raise
        abort(400, description="Apple purchase could not be verified.")


def save_purchase(user, provider, verified):
    if verified["owner"] != user.id:
        abort(403, description="Purchase does not belong to this account.")
    subscription = db.session.execute(
        db.select(Subscription)
        .where(
            Subscription.provider == provider,
            Subscription.external_id == verified["external_id"],
        )
        .with_for_update()
    ).scalar_one_or_none()
    if subscription and subscription.user_id != user.id:
        abort(409, description="Purchase belongs to another account.")
    if subscription is None:
        subscription = Subscription(
            user_id=user.id, provider=provider, external_id=verified["external_id"]
        )
        db.session.add(subscription)
    subscription.product_id = verified["product_id"]
    subscription.state = verified["state"]
    subscription.expires_at = verified["expires_at"]
    subscription.purchase_reference = seal(verified["reference"])
    try:
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        abort(409, description="Purchase is being processed. Retry shortly.")
    if provider == "google" and verified.get("ack_pending"):
        from urllib.parse import quote

        response = verified["session"].post(
            f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{verified['package']}/purchases/subscriptions/{quote(verified['product_id'], safe='')}/tokens/{quote(verified['reference'], safe='')}:acknowledge",
            json={},
            timeout=15,
        )
        if response.status_code not in (200, 204):
            abort(
                503,
                description="Purchase verified; acknowledgement pending. Restore purchases to retry.",
            )
    return subscription


@billing.post("/api/v1/purchases/verify")
@require_user
def verify_purchase():
    data = fields(("provider", "purchase_token", "product_id"))
    provider = data["provider"]
    if (
        provider not in ("google", "apple")
        or not data["purchase_token"]
        or len(data["purchase_token"]) > 10000
    ):
        abort(400, description="Invalid purchase.")
    product = current_app.config[
        "GOOGLE_PRODUCT_ID" if provider == "google" else "APPLE_PRODUCT_ID"
    ]
    if data["product_id"] != product:
        abort(400, description="Unknown subscription product.")
    verified = (
        google_purchase(data["purchase_token"])
        if provider == "google"
        else apple_purchase(data["purchase_token"])
    )
    save_purchase(g.user, provider, verified)
    return jsonify(sign_entitlement(g.user))


@billing.post("/webhooks/google")
def google_webhook():
    config = current_app.config
    if not config["GOOGLE_PUSH_AUDIENCE"] or not config["GOOGLE_PUSH_EMAIL"]:
        abort(503)
    from google.oauth2 import id_token
    from google.auth.transport.requests import Request

    try:
        claims = id_token.verify_oauth2_token(
            request.headers.get("Authorization", "").removeprefix("Bearer "),
            Request(),
            audience=config["GOOGLE_PUSH_AUDIENCE"],
        )
        if (
            claims.get("email") != config["GOOGLE_PUSH_EMAIL"]
            or claims.get("email_verified") is not True
        ):
            abort(401)
        message = request.get_json()["message"]
        data = json.loads(base64.b64decode(message["data"], validate=True))
        event_id = "google:" + str(message["messageId"])
        if data.get("packageName") != config["GOOGLE_PACKAGE_NAME"]:
            abort(400)
        notice = data.get("subscriptionNotification")
        if not notice:
            return jsonify(ok=True)
        verified = google_purchase(notice["purchaseToken"])
    except (ValueError, KeyError, TypeError):
        abort(400)
    return process_event(event_id, "google", verified)


@billing.post("/webhooks/apple")
def apple_webhook():
    client, verifier = apple_clients()
    try:
        notice = verifier.verify_and_decode_notification(
            request.get_json()["signedPayload"]
        )
        tx = verifier.verify_and_decode_signed_transaction(
            notice.data.signedTransactionInfo
        )
        event_id = "apple:" + notice.notificationUUID
        verified = apple_purchase(tx.originalTransactionId)
    except Exception:
        abort(400)
    return process_event(event_id, "apple", verified)


def process_event(event_id, provider, verified):
    if len(event_id) > 200:
        abort(400)
    if db.session.get(ProviderEvent, event_id):
        return jsonify(ok=True)
    user = db.session.get(User, verified["owner"]) if verified["owner"] else None
    if user is None:
        abort(409, description="Account not linked yet. Retry later.")
    save_purchase(user, provider, verified)
    db.session.add(ProviderEvent(id=event_id, provider=provider))
    try:
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
    return jsonify(ok=True)
