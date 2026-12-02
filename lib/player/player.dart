import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../island.dart';
import '../ui/ask.dart';
import 'now_playing.dart';

/// Something to listen to: a radio station, say.
class Track {
  const Track({required this.url, required this.title, this.subtitle = '', this.image = '', this.source = ''});
  final String url, title, subtitle, image;

  /// Where it comes from ("Radio"), shown above the title on Now Playing.
  final String source;
}

/// Korie's own player: sound in the background. It never takes the screen; the island shows it
/// (OK opens Now Playing, the button beside it pauses, holding OK stops).
class KoriePlayer {
  KoriePlayer._();
  static final instance = KoriePlayer._();

  GlobalKey<NavigatorState>? navigator;
  final audio = AudioPlayback._();
}

class AudioPlayback extends ChangeNotifier {
  AudioPlayback._();

  AudioPlayer? _p;
  Track? now;
  bool playing = false;

  /// The next station (Radio sets it).
  Future<void> Function()? onNext;
  bool buffering = false;
  StreamSubscription? _sub;

  /// Plays [t]; true when it started.
  Future<bool> play(Track t) async {
    await stop();
    now = t;
    final p = AudioPlayer();
    _p = p;
    _sub = p.playerStateStream.listen((s) {
      playing = s.playing && s.processingState != ProcessingState.completed;
      buffering = s.processingState == ProcessingState.loading || s.processingState == ProcessingState.buffering;
      if (s.processingState == ProcessingState.completed) {
        stop();
        return;
      }
      _show();
    }, onError: (Object err, StackTrace _) => _failed(t, p, err));
    _show();
    try {
      await p.setAudioSource(AudioSource.uri(Uri.parse(t.url)));
      p.play();
    } catch (err) {
      debugPrint('korie: could not play ${t.title}: $err');
      final o = KoriePlayer.instance.navigator?.currentState?.overlay;
      await stop();
      if (o != null) showToast(o, 'Could not play ${t.title.isEmpty ? 'this' : t.title}');
      return false;
    }
    return true;
  }

  /// The stream broke while playing (the station went away, the network dropped): say so.
  Future<void> _failed(Track t, AudioPlayer p, Object err) async {
    if (_p != p) return;
    debugPrint('korie: sound stopped: $err');
    final o = KoriePlayer.instance.navigator?.currentState?.overlay;
    await stop();
    if (o != null && o.mounted) showToast(o, '${t.title.isEmpty ? 'This' : t.title} stopped playing');
  }

  Future<void> toggle() async {
    final p = _p;
    if (p == null) return;
    if (p.playing) {
      await p.pause();
    } else {
      await p.play();
    }
  }

  Future<void> stop() async {
    final p = _p;
    if (p == null) return;
    _p = null;
    await _sub?.cancel();
    await p.dispose();
    now = null;
    playing = false;
    buffering = false;
    _show();
  }

  void _show() {
    final t = now;
    Island.instance.set('player', [
      if (t != null)
        IslandItem(
          key: 'player',
          title: t.title.isEmpty ? 'Playing' : t.title,
          sub: buffering ? 'Loading…' : (t.subtitle.isNotEmpty ? t.subtitle : t.source),
          image: t.image.isNotEmpty ? t.image : null,
          icon: t.source == 'Radio' ? Icons.radio_rounded : null,
          playing: playing,
          rank: 30,
          onOk: () async => openNowPlaying(),
          onToggle: toggle,
          onHold: () => stop(),
          onNext: onNext,
        ),
    ]);
    notifyListeners();
  }

  void openNowPlaying() {
    final nav = KoriePlayer.instance.navigator?.currentState;
    if (nav == null || now == null) return;
    nav.push(PageRouteBuilder(pageBuilder: (_, _, _) => const NowPlaying(), transitionDuration: Duration.zero, reverseTransitionDuration: Duration.zero));
  }
}
