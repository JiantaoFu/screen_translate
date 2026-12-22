import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_flavor.dart';
import '../l10n/app_localizations.dart';
import '../providers/translation_provider.dart';
import '../services/firebase_analytics_service.dart';
import '../services/onboarding_gate.dart';
import '../services/overlay_service.dart';
import '../services/review_prompt_service.dart';

enum OnboardingStep { welcome, overlay, capture, mode }

/// First launch of a new install: the setup guide, then [home] in its place.
class OnboardingThenHome extends StatefulWidget {
  const OnboardingThenHome({super.key, required this.home, this.overlayService});

  final Widget home;
  final OverlayService? overlayService;

  @override
  State<OnboardingThenHome> createState() => _OnboardingThenHomeState();
}

class _OnboardingThenHomeState extends State<OnboardingThenHome> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => _done
      ? widget.home
      : OnboardingScreen(
          firstRun: true,
          overlayService: widget.overlayService,
          onDone: () async {
            await OnboardingGate.markDone();
            if (mounted) setState(() => _done = true);
          },
        );
}

/// The setup guide: a sample translation, what the app needs from Android
/// (one step each), and which translation mode to use.
///
/// Only what live translation can't work without is asked for: drawing over
/// other apps, which can be granted ahead, and screen capture, which Android
/// asks for on every start, so that step only explains it. Not here:
/// - the accessibility service is optional and has its own disclosure after
///   the first translation (AccessibilityFunnelReporter.maybeExplain); it
///   was moved off the first launch on purpose;
/// - notifications: only the capture service's status notification uses
///   them, and translation works the same without.
///
/// "Skip for now" leaves the guide from the first and last step and moves
/// past a permission step. Nothing is lost by skipping: Start asks for
/// whatever is missing, and Settings can open the guide again.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onDone,
    this.firstRun = false,
    this.overlayService,
  });

  final VoidCallback onDone;

  /// Preselects Cloud, the recommended mode. When the guide is opened again
  /// the mode in use is preselected instead. Either way the mode changes
  /// only when the user taps the button that names it.
  final bool firstRun;
  final OverlayService? overlayService;

  /// Whether the guide is on screen; the home screen underneath then keeps
  /// its own prompts to itself.
  static bool get isOpen => _open > 0;
  static int _open = 0;

  /// Opens the guide again, from Settings.
  static Future<void> open(BuildContext context, TranslationProvider provider) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (context) => ChangeNotifierProvider.value(
          value: provider,
          child: OnboardingScreen(onDone: () => Navigator.of(context).pop()),
        ),
      ));

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with WidgetsBindingObserver {
  static const _steps = OnboardingStep.values;
  static const _blue = Color(0xFF2563EB);

  late final OverlayService _overlay = widget.overlayService ?? OverlayService();
  OnboardingStep _step = OnboardingStep.welcome;
  bool _sampleTranslated = false;
  bool _overlayGranted = false;
  bool _finished = false;
  TranslationMode? _selected;

  @override
  void initState() {
    super.initState();
    OnboardingScreen._open++;
    WidgetsBinding.instance.addObserver(this);
    // Right after setup is no time to ask for a review.
    ReviewPromptService.suppressForRun();
    _selected = widget.firstRun
        ? TranslationMode.cloud
        : context.read<TranslationProvider>().translationMode;
    _trackStep();
    _checkOverlay();
  }

  @override
  void dispose() {
    OnboardingScreen._open--;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the "Display over other apps" page.
    if (state == AppLifecycleState.resumed) _checkOverlay();
  }

  Future<void> _checkOverlay() async {
    // Polls briefly: some phones report the grant a moment after we resume.
    final granted =
        await OverlayService.recheckOverlayPermission(_overlay.checkOverlayPermission);
    if (mounted) setState(() => _overlayGranted = granted);
  }

  void _trackStep() =>
      FirebaseAnalyticsService().trackScreenView('onboarding_${_step.name}');

  void _goTo(OnboardingStep step) {
    setState(() => _step = step);
    _trackStep();
  }

  void _next() => _goTo(_steps[_step.index + 1]);

  void _finish(String outcome) {
    if (_finished) return;
    _finished = true;
    FirebaseAnalyticsService().logEvent(
        'onboarding_finished', {'outcome': outcome, 'first_run': widget.firstRun ? 'yes' : 'no'});
    widget.onDone();
  }

  void _skip() {
    switch (_step) {
      case OnboardingStep.welcome:
      case OnboardingStep.mode:
        _finish('skipped_${_step.name}');
      case OnboardingStep.overlay:
      case OnboardingStep.capture:
        _next();
    }
  }

  void _confirmMode(TranslationMode mode) {
    context.read<TranslationProvider>().setTranslationMode(mode, userInitiated: true);
    _finish('mode_${mode.name}');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final (String label, VoidCallback action) = switch (_step) {
      OnboardingStep.welcome => _sampleTranslated
          ? (l.onboarding_continue, _next)
          : (l.onboarding_try_sample, () => setState(() => _sampleTranslated = true)),
      OnboardingStep.overlay => _overlayGranted
          ? (l.onboarding_continue, _next)
          : (l.go_to_settings, () => _overlay.requestOverlayPermission()),
      OnboardingStep.capture => (l.onboarding_continue, _next),
      OnboardingStep.mode => switch (_selected) {
          TranslationMode.cloud => (l.onboarding_use_cloud, () => _confirmMode(TranslationMode.cloud)),
          TranslationMode.onDevice => (l.onboarding_use_quick, () => _confirmMode(TranslationMode.onDevice)),
          // AI Enhanced in use (guide reopened): keep it unless one is picked.
          _ => (l.onboarding_continue, () => _finish('mode_kept')),
        },
    };

    return PopScope(
      canPop: _step == OnboardingStep.welcome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goTo(_steps[_step.index - 1]);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF7F8FA),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                child: Semantics(
                  label: '${_step.index + 1}/${_steps.length}',
                  child: Row(
                    children: [
                      for (final s in _steps)
                        Expanded(
                          child: Container(
                            height: 4,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: s.index <= _step.index ? _blue : Colors.blue.shade100,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    key: ValueKey(_step), // each step starts at its top
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          minHeight: (constraints.maxHeight - 32).clamp(0, double.infinity)),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: switch (_step) {
                            OnboardingStep.welcome => _welcome(l),
                            OnboardingStep.overlay => _overlayStep(l),
                            OnboardingStep.capture => _explained(Icons.screenshot,
                                l.screen_capture_permission_required, l.onboarding_capture_body),
                            OnboardingStep.mode => _modeStep(l),
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const Key('onboarding_primary'),
                          onPressed: action,
                          style: FilledButton.styleFrom(
                            backgroundColor: _blue,
                            minimumSize: const Size(0, 52),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: Text(label,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        ),
                      ),
                      TextButton(
                        key: const Key('onboarding_skip'),
                        onPressed: _skip,
                        child: Text(l.onboarding_skip),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(String text) => Text(text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, height: 1.25));

  Widget _body(String text) => Text(text,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 15, height: 1.45, color: Colors.grey[700]));

  Widget _welcome(AppLocalizations l) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _title(l.onboarding_welcome_title),
          const SizedBox(height: 10),
          _body(l.onboarding_welcome_body),
          const SizedBox(height: 20),
          SampleTranslation(translated: _sampleTranslated),
          const SizedBox(height: 10),
          Text(l.onboarding_sample_note,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          // Always laid out, so the sample doesn't jump when it appears.
          Visibility(
            visible: _sampleTranslated,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: TextButton(
              onPressed: () => setState(() => _sampleTranslated = false),
              child: Text(l.onboarding_show_original),
            ),
          ),
        ],
      );

  Widget _explained(IconData icon, String title, String body) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(color: Colors.blue.shade50, shape: BoxShape.circle),
            child: Icon(icon, size: 44, color: _blue),
          ),
          const SizedBox(height: 24),
          _title(title),
          const SizedBox(height: 12),
          _body(body),
        ],
      );

  Widget _overlayStep(AppLocalizations l) {
    final color = _overlayGranted ? Colors.green.shade700 : Colors.orange.shade900;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _explained(Icons.layers_outlined, l.onboarding_overlay_title,
            l.onboarding_overlay_body(AppFlavorConfig.launcherName)),
        const SizedBox(height: 24),
        Row(
          key: const Key('onboarding_overlay_status'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(_overlayGranted ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                size: 20, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(_overlayGranted ? l.onboarding_granted : l.onboarding_not_granted,
                  style: TextStyle(fontWeight: FontWeight.w600, color: color)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _modeStep(AppLocalizations l) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _title(l.onboarding_mode_title),
          const SizedBox(height: 20),
          _modeCard(
            mode: TranslationMode.cloud,
            icon: Icons.cloud_done_rounded,
            color: _blue,
            title: l.mode_cloud_title,
            subtitle: l.mode_cloud_subtitle,
            badge: l.onboarding_recommended,
            // Same wording as in Settings, in view before anything is agreed.
            notice: l.mode_cloud_data_notice,
          ),
          const SizedBox(height: 12),
          _modeCard(
            mode: TranslationMode.onDevice,
            icon: Icons.flash_on_rounded,
            color: const Color(0xFFFF8C00),
            title: l.mode_quick_title,
            subtitle: l.mode_quick_subtitle,
          ),
        ],
      );

  Widget _modeCard({
    required TranslationMode mode,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    String? badge,
    String? notice,
  }) {
    final selected = _selected == mode;
    final radius = BorderRadius.circular(16);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? _blue : Colors.grey.shade300, width: selected ? 2 : 1),
        ),
        child: InkWell(
          key: Key('onboarding_mode_${mode.name}'),
          borderRadius: radius,
          onTap: () => setState(() => _selected = mode),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, color: color),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(title,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          if (badge != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                  color: Colors.blue.shade50,
                                  borderRadius: BorderRadius.circular(8)),
                              child: Text(badge,
                                  style: const TextStyle(
                                      fontSize: 11, fontWeight: FontWeight.w600, color: _blue)),
                            ),
                        ],
                      ),
                    ),
                    Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: selected ? _blue : Colors.grey),
                  ],
                ),
                const SizedBox(height: 6),
                Text(subtitle, style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                if (notice != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    key: const Key('onboarding_cloud_notice'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.privacy_tip_outlined, size: 15, color: Colors.grey[700]),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(notice,
                            style:
                                TextStyle(fontSize: 12, height: 1.4, color: Colors.grey[700])),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A comic panel whose two lines switch from the original to the user's
/// language. Everything is drawn and translated ahead of time: no image,
/// model, network or permission involved, and the caption says so.
class SampleTranslation extends StatelessWidget {
  const SampleTranslation({super.key, required this.translated});

  final bool translated;

  static const japanese = ['待て！そのドアを開けるな！', 'もう遅い…開いてるよ。'];
  static const english = ["Wait! Don't open that door!", "Too late... it's already open."];

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    // Like the default language pair: from Japanese, or for Japanese from
    // English.
    final source = Localizations.localeOf(context).languageCode == 'ja' ? english : japanese;
    final shown = translated ? [l.onboarding_sample_line1, l.onboarding_sample_line2] : source;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1E293B), Color(0xFF475569)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        border: Border.all(color: Colors.black87, width: 3),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerLeft, child: _bubble(shown[0])),
          const SizedBox(height: 8),
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.directions_run_rounded, size: 56, color: Colors.white70),
              SizedBox(width: 36),
              Icon(Icons.meeting_room_rounded, size: 76, color: Color(0xFFFBBF24)),
            ],
          ),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerRight, child: _bubble(shown[1])),
        ],
      ),
    );
  }

  Widget _bubble(String text) => FractionallySizedBox(
        widthFactor: 0.8,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: translated ? const Color(0xFFDBEAFE) : Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600, color: Colors.black87)),
        ),
      );
}
