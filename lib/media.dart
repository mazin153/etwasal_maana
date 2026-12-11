import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'common.dart';
import 'push.dart';

const _maxBytes = 25 * 1024 * 1024;
const _types = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'gif': 'image/gif',
  'mp4': 'video/mp4', 'mov': 'video/quicktime', 'm4a': 'audio/mp4', 'mp3': 'audio/mpeg', 'pdf': 'application/pdf',
};

String _ext(String name) {
  final e = name.contains('.') ? name.split('.').last.toLowerCase() : 'bin';
  return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(e) ? e : 'bin';
}

String _newPath(String chatId, String name) => '$chatId/$myId/${DateTime.now().microsecondsSinceEpoch}.${_ext(name)}';

/// Uploads a file then creates its message. Removes the upload if the message fails.
Future<void> sendMedia(BuildContext context, String chatId, XFile file, String kind, {Object? replyTo}) async {
  final tooBig = context.t('الحد الأقصى 25 ميجابايت', 'Maximum size is 25 MB');
  if (await file.length() > _maxBytes) throw _Message(tooBig);
  final path = _newPath(chatId, file.name);
  final storage = db.storage.from('media');
  await storage.uploadBinary(path, await file.readAsBytes(),
      fileOptions: FileOptions(contentType: _types[_ext(file.name)] ?? 'application/octet-stream'));
  try {
    final row = await db
        .from('messages')
        .insert({
          'conversation_id': chatId,
          'sender_id': myId,
          'body': '',
          'kind': kind,
          'media_path': path,
          'file_name': file.name.characters.take(200).toString(),
          'reply_to': replyTo,
        })
        .select('id')
        .single();
    notifyMessage(row['id'] as String);
  } catch (_) {
    await storage.remove([path]);
    rethrow;
  }
}

class _Message implements Exception {
  _Message(this.text);
  final String text;
  @override
  String toString() => text;
}

/// Copies a message (text or media) into another chat.
Future<void> forwardMessage(Map<String, dynamic> m, String target) async {
  String? path;
  if (m['media_path'] != null) {
    path = _newPath(target, m['media_path'] as String);
    await db.storage.from('media').copy(m['media_path'] as String, path);
  }
  final row = await db
      .from('messages')
      .insert({
        'conversation_id': target,
        'sender_id': myId,
        'body': m['body'],
        'kind': m['kind'],
        'media_path': path,
        'file_name': m['file_name'],
        'forwarded': true,
      })
      .select('id')
      .single();
  notifyMessage(row['id'] as String);
}

/// Shows the attachment menu and returns the picked file with its kind.
Future<(XFile, String)?> pickAttachment(BuildContext context) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final item in [
          ('image', Icons.photo, c.t('صورة', 'Photo')),
          ('camera', Icons.photo_camera, c.t('الكاميرا', 'Camera')),
          ('video', Icons.videocam, c.t('فيديو', 'Video')),
          ('file', Icons.attach_file, c.t('ملف', 'File')),
        ])
          ListTile(leading: Icon(item.$2), title: Text(item.$3), onTap: () => Navigator.pop(c, item.$1)),
      ]),
    ),
  );
  if (choice == null) return null;
  final picker = ImagePicker();
  final file = switch (choice) {
    'image' => await picker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 80),
    'camera' => await picker.pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 80),
    'video' => await picker.pickVideo(source: ImageSource.gallery),
    _ => await openFile(),
  };
  return file == null ? null : (file, choice == 'camera' ? 'image' : choice);
}

/// Mic button: tap to record, then send or cancel.
class VoiceButton extends StatefulWidget {
  const VoiceButton({super.key, required this.onRecorded});
  final Future<void> Function(XFile file) onRecorded;
  @override
  State<VoiceButton> createState() => _VoiceButtonState();
}

class _VoiceButtonState extends State<VoiceButton> {
  final _recorder = AudioRecorder();
  bool _recording = false;

  @override
  void dispose() {
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _start() => guard(context, () async {
        final denied = context.t('اسمح باستخدام الميكروفون', 'Microphone permission is needed');
        if (!await _recorder.hasPermission()) {
          if (mounted) toast(context, denied);
          return;
        }
        final dir = await getTemporaryDirectory();
        await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc),
            path: '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a');
        if (mounted) setState(() => _recording = true);
      });

  Future<void> _stop(bool send) async {
    final path = await _recorder.stop();
    if (!mounted) return;
    setState(() => _recording = false);
    if (send && path != null) await widget.onRecorded(XFile(path, name: 'voice.m4a'));
  }

  @override
  Widget build(BuildContext context) => _recording
      ? Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(onPressed: () => _stop(false), icon: const Icon(Icons.delete_outline)),
          IconButton.filled(
              style: IconButton.styleFrom(backgroundColor: Colors.red),
              tooltip: context.t('إرسال التسجيل', 'Send recording'),
              onPressed: () => _stop(true),
              icon: const Icon(Icons.stop)),
        ])
      : IconButton(onPressed: _start, icon: const Icon(Icons.mic));
}

/// The media part of a message bubble. Signed links expire after one hour.
class MediaContent extends StatefulWidget {
  const MediaContent(this.message, {super.key});
  final Map<String, dynamic> message;
  @override
  State<MediaContent> createState() => _MediaContentState();
}

final _links = <String, (String, DateTime)>{};

Future<String> _signedUrl(String path) async {
  final cached = _links[path];
  if (cached != null && cached.$2.isAfter(DateTime.now())) return cached.$1;
  final url = await db.storage.from('media').createSignedUrl(path, 3600);
  _links[path] = (url, DateTime.now().add(const Duration(minutes: 50)));
  return url;
}

class _MediaContentState extends State<MediaContent> {
  late Future<String> _url = _signedUrl(widget.message['media_path'] as String);

  @override
  Widget build(BuildContext context) {
    final kind = widget.message['kind'] as String;
    final name = widget.message['file_name'] as String? ?? '';
    return FutureBuilder<String>(
      future: _url,
      builder: (context, snap) {
        if (snap.hasError) {
          return TextButton.icon(
            onPressed: () => setState(() {
              _url = _signedUrl(widget.message['media_path'] as String);
            }),
            icon: const Icon(Icons.refresh),
            label: Text(context.t('تعذر التحميل', 'Could not load')),
          );
        }
        final url = snap.data;
        if (url == null) {
          return const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator());
        }
        void openOutside() => guard(context, () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
        return switch (kind) {
          'image' => GestureDetector(
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                          backgroundColor: Colors.black,
                          appBar: AppBar(),
                          body: Center(child: InteractiveViewer(child: Image.network(url)))))),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(url,
                    width: 220,
                    height: 220,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Icon(Icons.broken_image, size: 64)),
              ),
            ),
          'audio' => _Audio(url),
          _ => TextButton.icon(
              onPressed: openOutside,
              icon: Icon(kind == 'video' ? Icons.play_circle : Icons.insert_drive_file, size: 32),
              label: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
        };
      },
    );
  }
}

class _Audio extends StatefulWidget {
  const _Audio(this.url);
  final String url;
  @override
  State<_Audio> createState() => _AudioState();
}

class _AudioState extends State<_Audio> {
  final _player = AudioPlayer();
  late final List<StreamSubscription<dynamic>> _subs;
  Duration _position = Duration.zero, _length = Duration.zero;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _subs = [
      _player.onPlayerStateChanged.listen((s) => setState(() => _playing = s == PlayerState.playing)),
      _player.onPositionChanged.listen((p) => setState(() => _position = p)),
      _player.onDurationChanged.listen((d) => setState(() => _length = d)),
    ];
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _playing ? _position : _length;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        icon: Icon(_playing ? Icons.pause_circle : Icons.play_circle, size: 34),
        onPressed: () => guard(context, () => _playing ? _player.pause() : _player.play(UrlSource(widget.url))),
      ),
      SizedBox(
        width: 120,
        child: LinearProgressIndicator(
            value: _length.inMilliseconds == 0
                ? 0
                : (_position.inMilliseconds / _length.inMilliseconds).clamp(0.0, 1.0)),
      ),
      const SizedBox(width: 8),
      Text('${shown.inMinutes}:${(shown.inSeconds % 60).toString().padLeft(2, '0')}'),
    ]);
  }
}
