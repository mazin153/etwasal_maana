import 'dart:math';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'common.dart';

Future<String> _installId() async {
  final prefs = await SharedPreferences.getInstance();
  var id = prefs.getString('install_id');
  if (id == null || id.length < 8) {
    final r = Random.secure();
    id = List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join();
    await prefs.setString('install_id', id);
  }
  return id;
}

/// Sends device model, Android version and app version (no personal content).
Future<void> reportDevice() async {
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    final pkg = await PackageInfo.fromPlatform();
    await db.rpc('report_device', params: {
      'p_install': await _installId(),
      'p_maker': info.manufacturer,
      'p_model': info.model,
      'p_os': 'Android ${info.version.release}',
      'p_app': '${pkg.version}+${pkg.buildNumber}',
    });
  } catch (_) {
    // Statistics are best-effort and must never disturb the user.
  }
}

String get _locKey => 'share_location_$myId';

Future<bool> locationEnabled() async => (await SharedPreferences.getInstance()).getBool(_locKey) ?? false;

Future<void> _sendLocation() async {
  final pos = await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 15)),
  );
  await db.rpc('share_location', params: {'p_lat': pos.latitude, 'p_lon': pos.longitude});
}

/// Only runs while the app is open, and only if the user opted in.
Future<void> refreshLocationIfEnabled() async {
  try {
    if (!await locationEnabled()) return;
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return;
    await _sendLocation();
  } catch (_) {}
}

class LocationTile extends StatefulWidget {
  const LocationTile({super.key});
  @override
  State<LocationTile> createState() => _LocationTileState();
}

class _LocationTileState extends State<LocationTile> {
  bool _on = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    locationEnabled().then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  Future<void> _toggle(bool want) async {
    if (_busy) return;
    setState(() => _busy = true);
    final c = context;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (want) {
        final ok = await showDialog<bool>(
          context: c,
          builder: (d) => AlertDialog(
            title: Text(c.t('مشاركة الموقع التقريبي', 'Share approximate location')),
            content: Text(c.t(
              'اختياري. يُحفظ موقعك التقريبي فقط (بدقة نحو 1 كم) ويظهر للمطوّر على خريطة الإحصائيات. يُرسل أثناء استخدامك التطبيق فقط، ويمكنك الإيقاف في أي وقت وسيُحذف موقعك فورًا.',
              'Optional. Only your approximate location (about 1 km) is stored and shown to the developer on a statistics map. It is sent only while you use the app. You can turn it off any time and it is deleted immediately.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: Text(c.t('إلغاء', 'Cancel'))),
              FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(c.t('أوافق', 'I agree'))),
            ],
          ),
        );
        if (ok != true) return;
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
        if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
          if (c.mounted) toast(c, c.t('لم يتم منح إذن الموقع', 'Location permission was not granted'));
          return;
        }
        if (!await Geolocator.isLocationServiceEnabled()) {
          if (c.mounted) toast(c, c.t('فعّل خدمة الموقع في الهاتف', 'Turn on location services'));
          return;
        }
        await _sendLocation();
        await prefs.setBool(_locKey, true);
        if (mounted) setState(() => _on = true);
      } else {
        await db.rpc('stop_sharing_location');
        await prefs.setBool(_locKey, false);
        if (mounted) setState(() => _on = false);
      }
    } catch (e) {
      if (c.mounted) toast(c, errorText(c, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        secondary: const Icon(Icons.location_on_outlined),
        title: Text(context.t('مشاركة موقعي التقريبي', 'Share my approximate location')),
        subtitle: Text(context.t('اختياري · أثناء استخدام التطبيق فقط', 'Optional · only while using the app')),
        value: _on,
        onChanged: _busy ? null : _toggle,
      );
}
