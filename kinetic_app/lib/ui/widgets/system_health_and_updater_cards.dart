import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/theme/kinetic_tokens.dart';
import '../../services/github_updater_service.dart';
import '../../services/native_alarm_bridge.dart';

/// System & Notification Health Card + Kinetic GitHub OTA Updater Card
/// Matches Figma Screen `06 / Settings & GitHub Updater`.
class SystemHealthAndUpdaterCards extends StatefulWidget {
  final bool isDark;
  const SystemHealthAndUpdaterCards({super.key, required this.isDark});

  @override
  State<SystemHealthAndUpdaterCards> createState() =>
      _SystemHealthAndUpdaterCardsState();
}

class _SystemHealthAndUpdaterCardsState
    extends State<SystemHealthAndUpdaterCards> {
  Map<String, dynamic> _health = {};
  bool _loadingHealth = true;

  bool _checkingUpdate = false;
  bool _downloading = false;
  double _downloadProgress = 0.0;
  GithubReleaseInfo? _latestRelease;
  String? _updateMessage;
  String _repo = GithubUpdaterService.defaultRepo;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final results = await Future.wait([
      NativeAlarmBridge.getNotificationHealth(),
      GithubUpdaterService.getConfiguredRepo(),
    ]);
    if (!mounted) return;
    setState(() {
      _health = results[0] as Map<String, dynamic>;
      _repo = results[1] as String;
      _loadingHealth = false;
    });
  }

  Future<void> _checkUpdates() async {
    if (_checkingUpdate || _downloading) return;
    setState(() {
      _checkingUpdate = true;
      _updateMessage = null;
    });

    try {
      final info = await GithubUpdaterService.checkForUpdate(repoOverride: _repo);
      if (!mounted) return;
      if (info == null) {
        setState(() {
          _latestRelease = null;
          _updateMessage = 'No GitHub release found for $_repo yet.';
          _checkingUpdate = false;
        });
      } else {
        setState(() {
          _latestRelease = info;
          _updateMessage = info.isNewer
              ? 'Update ${info.version} is ready to install.'
              : 'You are on the latest version (v${GithubUpdaterService.currentVersion}).';
          _checkingUpdate = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _updateMessage = 'Update check failed. Verify network connection.';
      });
    }
  }

  Future<void> _downloadAndInstall() async {
    final rel = _latestRelease;
    if (rel == null || _downloading) return;
    setState(() {
      _downloading = true;
      _downloadProgress = 0.0;
      _updateMessage = 'Downloading ${rel.assetName ?? "APK"}...';
    });

    final ok = await GithubUpdaterService.downloadAndInstall(
      rel,
      onProgress: (p) {
        if (mounted) {
          setState(() => _downloadProgress = p);
        }
      },
    );

    if (!mounted) return;
    setState(() {
      _downloading = false;
      _updateMessage = ok
          ? 'Installer opened. Follow Android prompt to finish update.'
          : 'Enable "Install unknown apps" for Kinetic, then tap again.';
    });
  }

  void _editRepoDialog() {
    final ctrl = TextEditingController(text: _repo);
    final isDark = widget.isDark;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: KineticTokens.surface(isDark),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: KineticTokens.borderSubtle(isDark)),
          borderRadius: BorderRadius.circular(KineticTokens.radiusMd),
        ),
        title: Text(
          'GITHUB REPOSITORY',
          style: GoogleFonts.spaceMono(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.2,
            color: KineticTokens.amber(isDark),
          ),
        ),
        content: TextField(
          controller: ctrl,
          style: GoogleFonts.spaceMono(
            fontSize: 13,
            color: KineticTokens.textPrimary(isDark),
          ),
          decoration: InputDecoration(
            hintText: 'owner/repo',
            hintStyle: GoogleFonts.spaceMono(
              fontSize: 12,
              color: KineticTokens.textMuted(isDark),
            ),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: KineticTokens.borderStrong(isDark)),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: KineticTokens.amber(isDark)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'CANCEL',
              style: GoogleFonts.spaceMono(
                fontSize: 11,
                color: KineticTokens.textMuted(isDark),
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: KineticTokens.amber(isDark),
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(KineticTokens.radiusSm),
              ),
            ),
            onPressed: () async {
              final next = ctrl.text.trim();
              if (next.contains('/')) {
                await GithubUpdaterService.setConfiguredRepo(next);
                if (mounted) {
                  setState(() => _repo = next);
                }
                if (ctx.mounted) Navigator.pop(ctx);
              }
            },
            child: Text(
              'SAVE',
              style: GoogleFonts.spaceMono(
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final surface = KineticTokens.surface(isDark);
    final border = KineticTokens.borderSubtle(isDark);
    final textPrimary = KineticTokens.textPrimary(isDark);
    final textSecondary = KineticTokens.textSecondary(isDark);
    final textMuted = KineticTokens.textMuted(isDark);
    final amber = KineticTokens.amber(isDark);
    final success = KineticTokens.success(isDark);
    final danger = KineticTokens.danger(isDark);

    final notifOk = _health['notificationsEnabled'] == true;
    final promotedOk = _health['promotedEnabled'] == true;
    final exactOk = _health['exactAlarms'] == true;
    final accessOk = _health['accessibilityEnabled'] == true;
    final batteryOk = _health['batteryIgnored'] == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. System & Notifications Health Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: surface,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(KineticTokens.radiusMd),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'SYSTEM & NOTIFICATIONS HEALTH',
                    style: GoogleFonts.spaceMono(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      color: amber,
                    ),
                  ),
                  GestureDetector(
                    onTap: _loadInitial,
                    child: Icon(Icons.refresh, size: 16, color: textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loadingHealth)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation(amber),
                      ),
                    ),
                  ),
                )
              else ...[
                _healthRow(
                  'Live Updates / Now Bar',
                  promotedOk ? 'PROMOTED ✓' : 'TAP TO ENABLE',
                  promotedOk ? success : amber,
                  textPrimary,
                  onTap: () async {
                    await NativeAlarmBridge.openPromotedNotificationSettings();
                    await Future.delayed(const Duration(milliseconds: 500));
                    _loadInitial();
                  },
                ),
                const SizedBox(height: 10),
                _healthRow(
                  'Push Notifications',
                  notifOk ? 'ENABLED ✓' : 'DISABLED',
                  notifOk ? success : danger,
                  textPrimary,
                  onTap: NativeAlarmBridge.openPromotedNotificationSettings,
                ),
                const SizedBox(height: 10),
                _healthRow(
                  'Exact Alarms Permission',
                  exactOk ? 'GRANTED ✓' : 'RESTRICTED',
                  exactOk ? success : amber,
                  textPrimary,
                ),
                const SizedBox(height: 10),
                _healthRow(
                  'Void Accessibility Service',
                  accessOk ? 'RUNNING ✓' : 'INACTIVE',
                  accessOk ? success : textMuted,
                  textPrimary,
                ),
                const SizedBox(height: 10),
                _healthRow(
                  'Battery Optimization',
                  batteryOk ? 'UNRESTRICTED ✓' : 'OPTIMIZED',
                  batteryOk ? success : textSecondary,
                  textPrimary,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. Kinetic GitHub OTA Updater Card (Tsukiyomi pattern)
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: surface,
            border: Border.all(
              color: (_latestRelease?.isNewer == true) ? amber : border,
            ),
            borderRadius: BorderRadius.circular(KineticTokens.radiusMd),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'KINETIC OTA UPDATER',
                    style: GoogleFonts.spaceMono(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      color: amber,
                    ),
                  ),
                  GestureDetector(
                    onTap: _editRepoDialog,
                    child: Text(
                      _repo,
                      style: GoogleFonts.spaceMono(
                        fontSize: 9,
                        color: textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _latestRelease?.isNewer == true
                    ? '${_latestRelease!.version} Available'
                    : 'Kinetic v${GithubUpdaterService.currentVersion}',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _updateMessage ??
                    'Checks GitHub Releases for the latest ABI-matched APK and installs in-app.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color: textSecondary,
                  height: 1.4,
                ),
              ),
              if (_latestRelease?.isNewer == true) ...[
                const SizedBox(height: 8),
                Text(
                  _latestRelease!.notes,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceMono(
                    fontSize: 10,
                    color: textMuted,
                    height: 1.4,
                  ),
                ),
              ],
              if (_downloading) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: _downloadProgress > 0 ? _downloadProgress : null,
                    minHeight: 6,
                    backgroundColor: border,
                    valueColor: AlwaysStoppedAnimation(amber),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: amber,
                  foregroundColor: const Color(0xFF070708),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _downloading
                    ? null
                    : (_latestRelease?.isNewer == true
                        ? _downloadAndInstall
                        : _checkUpdates),
                child: Text(
                  _downloading
                      ? 'DOWNLOADING ${(_downloadProgress * 100).round()}%'
                      : _checkingUpdate
                          ? 'CHECKING GITHUB...'
                          : _latestRelease?.isNewer == true
                              ? 'DOWNLOAD & INSTALL ${_latestRelease!.version}'
                              : 'CHECK FOR UPDATES',
                  style: GoogleFonts.spaceMono(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _healthRow(
    String label,
    String status,
    Color statusColor,
    Color labelColor, {
    VoidCallback? onTap,
  }) {
    final row = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: labelColor,
            ),
          ),
        ),
        Text(
          status,
          style: GoogleFonts.spaceMono(
            fontSize: 9,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.6,
            color: statusColor,
          ),
        ),
      ],
    );
    if (onTap == null) return row;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: row,
    );
  }
}
