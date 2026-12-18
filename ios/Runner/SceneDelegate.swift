import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
    private var privacyCover: UIView?

    override func sceneWillResignActive(_ scene: UIScene) {
        super.sceneWillResignActive(scene)
        guard let window = window else { return }
        let cover = UIView(frame: window.bounds)
        cover.backgroundColor = UIColor(red: 16/255, green: 32/255, blue: 51/255, alpha: 1)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(cover)
        privacyCover = cover
    }

    override func sceneDidBecomeActive(_ scene: UIScene) {
        super.sceneDidBecomeActive(scene)
        privacyCover?.removeFromSuperview()
        privacyCover = nil
    }
}
