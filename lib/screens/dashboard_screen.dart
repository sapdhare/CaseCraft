import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import '../models/schedule_model.dart';
import '../state/app_state.dart';
import '../widgets/app_ui.dart';
import 'case_detail_screen.dart';
import 'case_form_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return RefreshIndicator(
      onRefresh: s.load,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _top(context, s)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: _metrics(context, s),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 26, 20, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Next on your desk',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: ink,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const CaseFormScreen()),
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New case'),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _nextCard(context, s),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
              child: const Text(
                'Today\'s rhythm',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: ink,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
            sliver: s.todaySchedule.isEmpty
                ? SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.event_note_rounded,
                      title: 'No recurring blocks today',
                      message:
                          'Add your chambers, meetings, drafting and court routine so you can see your availability at a glance.',
                    ),
                  )
                : SliverList.builder(
                    itemCount: s.todaySchedule.length,
                    itemBuilder: (_, i) {
                      final item = s.todaySchedule[i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SurfaceCard(
                          child: Row(
                            children: [
                              Container(
                                width: 4,
                                height: 54,
                                decoration: BoxDecoration(
                                  color: gold,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: ink,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      '${formatMinutes(item.startMinutes)}–${formatMinutes(item.endMinutes)} • ${item.category}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              StatusPill(
                                item.location.isEmpty
                                    ? 'Routine'
                                    : item.location,
                                color: const Color(0xFF738596),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _top(BuildContext context, AppState s) => Container(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
    decoration: const BoxDecoration(
      color: ink,
      borderRadius: BorderRadius.only(
        bottomLeft: Radius.circular(32),
        bottomRight: Radius.circular(32),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const BrandMark(size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'GOOD ${DateTime.now().hour < 12
                        ? 'MORNING'
                        : DateTime.now().hour < 18
                        ? 'AFTERNOON'
                        : 'EVENING'}',
                    style: TextStyle(
                      color: gold,
                      fontSize: 10,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    s.practitionerName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Reminders are managed in More → Reminders.'),
                ),
              ),
              icon: const Icon(
                Icons.notifications_none_rounded,
                color: Colors.white,
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        Text(
          'Keep the practice moving.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: .75),
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 5),
        const Text(
          'Know what is due.\nKnow what is next.',
          style: TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.w900,
            height: 1.02,
          ),
        ),
      ],
    ),
  );

  Widget _metrics(BuildContext context, AppState s) {
    final tiles = [
      MetricTile(
        label: 'Active cases',
        value: '${s.activeCount}',
        icon: Icons.folder_copy_rounded,
        accent: const Color(0xFF314761),
      ),
      MetricTile(
        label: 'Next 7 days',
        value: '${s.upcoming7}',
        icon: Icons.date_range_rounded,
        accent: gold,
      ),
      MetricTile(
        label: 'Need update',
        value: '${s.needsUpdate.length}',
        icon: Icons.bolt_rounded,
        accent: danger,
      ),
      MetricTile(
        label: 'Fees remaining',
        value: rupees(s.outstandingFees),
        icon: Icons.payments_outlined,
        accent: success,
      ),
    ];
    final perRow = MediaQuery.sizeOf(context).width >= 760 ? 4 : 2;
    // Rows size to their content, unlike a fixed-ratio grid that overflows with big text.
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += perRow)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = i; j < i + perRow; j++) ...[
                    if (j > i) const SizedBox(width: 12),
                    Expanded(child: tiles[j]),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _nextCard(BuildContext context, AppState s) {
    final c = s.nextHearing;
    if (c == null) {
      return SurfaceCard(
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: success.withValues(alpha: .1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.done_all_rounded, color: success),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No hearing scheduled next',
                    style: TextStyle(fontWeight: FontWeight.w900, color: ink),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Your active matters are clear for now.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return SurfaceCard(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => CaseDetailScreen(item: c)),
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color: gold.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Column(
              children: [
                Text(
                  '${c.nextHearing!.day}',
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                    color: ink,
                  ),
                ),
                Text(
                  '${c.nextHearing!.month}'.padLeft(2, '0'),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: gold,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.caseTitle,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${c.caseNumber.isEmpty ? 'Matter' : c.caseNumber} • ${c.court.isEmpty ? 'Court not set' : c.court}',
                  style: const TextStyle(fontSize: 12, color: muted),
                ),
                const SizedBox(height: 8),
                StatusPill(
                  c.hearingPurpose.isEmpty ? 'Hearing' : c.hearingPurpose,
                ),
              ],
            ),
          ),
          const Icon(Icons.arrow_forward_ios_rounded, size: 16, color: muted),
        ],
      ),
    );
  }
}
