import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'common.dart';

bool _showing = false;

/// Checks the published version. [force] ignores a previously skipped version;
/// [report] also tells the user when they are already up to date or offline.
Future<void> checkUpdate(BuildContext context, {bool force = false, bool report = false}) async {
  if (_showing) return;
  try {
    final rows = await db.rpc('latest_version') as List;
    final pkg = await PackageInfo.fromPlatform();
    final mine = int.tryParse(pkg.buildNumber) ?? 0;
    final latest = rows.isEmpty ? null : Map<String, dynamic>.from(rows.first as Map);
    if (latest == null || (latest['version_code'] as int) <= mine) {
      if (report && context.mounted) toast(context, context.t('أنت تستخدم أحدث إصدار', 'You are on the latest version'));
      return;
    }
    final code = latest['version_code'] as int;
    final mandatory = latest['mandatory'] == true;
    final prefs = await SharedPreferences.getInstance();
    if (!mandatory && !force && prefs.getInt('skipped_version') == code) return;
    if (!context.mounted) return;
    _showing = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: !mandatory,
      builder: (d) => PopScope(
        canPop: !mandatory,
        child: AlertDialog(
          title: Text(d.t('تحديث جديد ${latest['version_name']}', 'New update ${latest['version_name']}')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.t('إصدارك الحالي: ${pkg.version}', 'Your version: ${pkg.version}')),
              const SizedBox(height: 8),
              if ((latest['notes'] as String).isNotEmpty) Text(latest['notes'] as String),
              if (mandatory) ...[
                const SizedBox(height: 8),
                Text(d.t('هذا التحديث إجباري.', 'This update is required.'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ]),
          ),
          actions: [
            if (!mandatory)
              TextButton(
                onPressed: () async {
                  await prefs.setInt('skipped_version', code);
                  if (d.mounted) Navigator.pop(d);
                },
                child: Text(d.t('لاحقًا', 'Later')),
              ),
            FilledButton.icon(
              icon: const Icon(Icons.download),
              label: Text(d.t('تحميل التحديث', 'Download update')),
              onPressed: () async {
                final ok = await launchUrl(Uri.parse(latest['download_url'] as String), mode: LaunchMode.externalApplication);
                if (!ok && d.mounted) toast(d, d.t('تعذر فتح رابط التحميل', 'Could not open the download link'));
              },
            ),
          ],
        ),
      ),
    );
  } catch (e) {
    if (report && context.mounted) toast(context, errorText(context, e));
  } finally {
    _showing = false;
  }
}
