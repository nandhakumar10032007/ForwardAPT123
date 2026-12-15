import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/custom_test_session_service.dart';

class CustomTestResultScreen extends StatelessWidget {
  final CustomTestSessionService session;
  final VoidCallback onExit;
  final VoidCallback onBackToQuestions;
  const CustomTestResultScreen({
    super.key,
    required this.session,
    required this.onExit,
    required this.onBackToQuestions,
  });

  static const _primary = Color(0xFF4F46E5);
  static const _ink = Color(0xFF171923);
  static const _muted = Color(0xFF777A87);
  static const _lavender = Color(0xFFF0EEFF);
  static const _green = Color(0xFF15803D);
  static const _amber = Color(0xFFB45309);
  static const _red = Color(0xFFDC2626);

  String _number(double n) =>
      n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  String _time(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    return '${h > 0 ? '${h.toString().padLeft(2, '0')}:' : ''}${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Widget _panel(Widget child, {Color color = Colors.white}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFEAEAF2)),
    ),
    child: child,
  );
  Widget _heading(String text) => Text(
    text,
    style: const TextStyle(
      color: _ink,
      fontSize: 16,
      fontWeight: FontWeight.w800,
    ),
  );
  Widget _button(String label, VoidCallback? action) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: action,
      style: FilledButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ),
  );

  Widget _ring({
    required double progress,
    required double size,
    required Color color,
    required Color track,
    required Widget center,
    double stroke = 10,
  }) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween<double>(
            begin: 0,
            end: progress.clamp(0.0, 1.0).toDouble(),
          ),
          duration: const Duration(milliseconds: 850),
          curve: Curves.easeOutCubic,
          builder: (context, value, child) => SizedBox.expand(
            child: CircularProgressIndicator(
              value: value,
              strokeWidth: stroke,
              backgroundColor: track,
              valueColor: AlwaysStoppedAnimation<Color>(color),
              strokeCap: StrokeCap.round,
            ),
          ),
        ),
        Padding(padding: EdgeInsets.all(stroke + 5), child: center),
      ],
    ),
  );

  Widget _hero() {
    final score = session.finalScore;
    final max = session.maximumScore;
    final ratio = max > 0 ? score / max : 0.0;
    final best = session.resultData['isPersonalBest'] == true;
    final title = ratio >= .85
        ? 'Outstanding Performance!'
        : ratio >= .6
        ? 'Great Work!'
        : ratio >= .35
        ? 'Good Progress!'
        : 'Every Attempt Counts!';
    return _panel(
      Column(
        children: [
          const Text(
            'Custom Test Result',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF3730A3),
              fontSize: 23,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            '${session.testId} · Test Completed',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 20),
          _ring(
            progress: ratio,
            size: 132,
            color: _primary,
            track: const Color(0xFFDCD8FF),
            center: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'FINAL SCORE',
                  style: TextStyle(
                    fontSize: 10,
                    color: _muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _number(score),
                    style: const TextStyle(
                      fontSize: 32,
                      height: 1.1,
                      color: _ink,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Text(
                  'out of ${_number(max)}',
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
          if (best) ...[
            const SizedBox(height: 14),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.emoji_events_rounded, color: _amber, size: 21),
                SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'New Personal Best!',
                    style: TextStyle(
                      color: _amber,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text(
            ratio >= .6
                ? 'Keep up the great work. Aim even higher next time.'
                : 'Keep practising. Build your skills with every test.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
        ],
      ),
      color: _lavender,
    );
  }

  Widget _stat(String label, String value, IconData icon, Color color) =>
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFEAEAF2)),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withAlpha(20),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: color, size: 19),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      color: color,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    label,
                    style: const TextStyle(color: _muted, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
  Widget _stats() => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: _stat(
              'Total Questions',
              '${session.totalQuestions}',
              Icons.format_list_bulleted_rounded,
              _primary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _stat(
              'Solved',
              '${session.solvedQuestions}',
              Icons.check_circle_outline,
              _green,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: _stat(
              'Unsolved',
              '${session.unsolvedQuestions}',
              Icons.radio_button_unchecked,
              _amber,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _stat(
              'Penalty Marks',
              session.totalPenalty == 0
                  ? '0'
                  : '−${_number(session.totalPenalty)}',
              Icons.trending_down_rounded,
              _red,
            ),
          ),
        ],
      ),
    ],
  );
  Widget _legend(String label, Color color) => Row(
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 7),
      Flexible(
        child: Text(label, style: const TextStyle(color: _ink, fontSize: 12)),
      ),
    ],
  );
  Widget _performance() {
    final ratio = session.totalQuestions > 0
        ? (session.solvedQuestions / session.totalQuestions)
              .clamp(0.0, 1.0)
              .toDouble()
        : 0.0;
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading('Performance Analysis'),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ring(
                progress: ratio,
                size: 94,
                color: _green,
                track: const Color(0xFFDCD8FF),
                stroke: 9,
                center: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${(ratio * 100).round()}%',
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text(
                      'Completed',
                      style: TextStyle(color: _muted, fontSize: 9),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _legend('Solved · ${session.solvedQuestions}', _green),
                    const SizedBox(height: 12),
                    _legend(
                      'Unsolved · ${session.unsolvedQuestions}',
                      const Color(0xFFB9B2F5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _timeCard(String label, String value, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(13),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Text(label, style: const TextStyle(color: _muted, fontSize: 11)),
        ],
      ),
    ),
  );
  Widget _timing() {
    final allocated = session.durationMinutes * 60;
    final start = session.testData['startedAt'];
    final end = session.testData['endedAt'];
    final available = start is Timestamp && end is Timestamp && allocated >= 0;
    final taken = available
        ? end
              .toDate()
              .difference(start.toDate())
              .inSeconds
              .clamp(0, allocated)
              .toInt()
        : 0;
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading('Time Analysis'),
          const SizedBox(height: 12),
          Row(
            children: [
              _timeCard('Allocated', _time(allocated), _primary),
              const SizedBox(width: 6),
              _timeCard('Taken', available ? _time(taken) : '—', _primary),
              const SizedBox(width: 6),
              _timeCard(
                'Remaining',
                available ? _time(allocated - taken) : '—',
                _green,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (session.isLoading) {
      return const Center(child: CircularProgressIndicator(color: _primary));
    }
    if (session.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(session.error!, textAlign: TextAlign.center),
        ),
      );
    }
    if (!session.isCompleted) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.hourglass_top_rounded,
                color: _primary,
                size: 48,
              ),
              const SizedBox(height: 16),
              _heading('Test in Progress'),
              const SizedBox(height: 8),
              const Text(
                'Complete your test to view the final result.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 20),
              _button('Back to Questions', onBackToQuestions),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Column(
              children: [
                if (constraints.maxWidth >= 760)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            _hero(),
                            const SizedBox(height: 10),
                            _stats(),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          children: [
                            _performance(),
                            const SizedBox(height: 10),
                            _timing(),
                          ],
                        ),
                      ),
                    ],
                  )
                else ...[
                  _hero(),
                  const SizedBox(height: 10),
                  _stats(),
                  const SizedBox(height: 10),
                  _performance(),
                  const SizedBox(height: 10),
                  _timing(),
                ],
                const SizedBox(height: 16),
                _button(
                  'Back to Custom Test',
                  session.isWriting ? null : onExit,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, child) => ColoredBox(
      color: const Color(0xFFF7F8FC),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              color: Colors.white,
              child: Row(
                children: [
                  Image.asset(
                    'assets/app_icon.png',
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'ForwardAPT',
                      style: TextStyle(
                        color: _ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Exit test',
                    onPressed: session.isWriting ? null : onExit,
                    icon: const Icon(
                      Icons.exit_to_app_rounded,
                      color: _primary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    ),
  );
}
