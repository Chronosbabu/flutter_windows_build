import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

/// ======================================================================
/// 📞 APPEL AUDIO ÉCOLE → PARENT
/// ----------------------------------------------------------------------
/// Seule l'école lance l'appel. Le son va directement de cet ordinateur au
/// téléphone du parent (WebRTC, codec Opus avec anti-écho, réduction de
/// bruit et réglage automatique du volume). Le serveur Render ne sert qu'à
/// faire sonner le téléphone et à échanger les « offres » de connexion :
/// il ne transporte jamais la voix.
///
/// Reconnexion automatique : si le réseau change ou coupe (Wi-Fi ⇄ 4G,
/// micro-coupure), l'école relance la connexion (redémarrage ICE) sans
/// raccrocher, comme WhatsApp.
/// ======================================================================

enum EtatAppel {
  preparation, // micro + connexion au serveur
  sonnerie, // le téléphone du parent sonne
  connexion, // le parent a décroché, l'audio s'établit
  enCours, // on se parle
  reconnexion, // coupure réseau, on relance sans raccrocher
  termine,
}

enum QualiteAppel { inconnue, bonne, moyenne, faible }

class AppelAudioEcole extends ChangeNotifier {
  AppelAudioEcole({
    required this.serverUrl,
    required this.schoolCode,
    required this.studentId,
    this.callerName = '',
  });

  final String serverUrl;
  final String schoolCode;
  final String studentId;
  final String callerName;

  EtatAppel etat = EtatAppel.preparation;
  QualiteAppel qualite = QualiteAppel.inconnue;
  String? callId;
  String messageFin = '';
  bool microCoupe = false;
  bool parentMicroCoupe = false;
  int telephonesSonnes = 0;
  DateTime? debutConversation;

  RTCPeerConnection? _pc;
  MediaStream? _micro;
  Timer? _pollTimer;
  Timer? _statsTimer;
  Timer? _deconnexionTimer;
  bool _pollEnCours = false;
  bool _ferme = false;
  bool _connecteSignale = false;
  int _versionReponseAppliquee = 0;
  int _versionOffre = 1;
  bool _redemarrageEnCours = false;
  final List<DateTime> _redemarrages = [];
  int _paquetsRecus = 0;
  int _paquetsPerdus = 0;

  Duration get duree => debutConversation == null
      ? Duration.zero
      : DateTime.now().difference(debutConversation!);

  // ------------------------------------------------------------------
  // HTTP
  // ------------------------------------------------------------------
  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body,
      {Duration timeout = const Duration(seconds: 15)}) async {
    final r = await http
        .post(Uri.parse('$serverUrl$path'),
            headers: {'Content-Type': 'application/json'},
            body: json.encode({'school_code': schoolCode, ...body}))
        .timeout(timeout);
    Map<String, dynamic> data = {};
    try {
      data = Map<String, dynamic>.from(json.decode(r.body) as Map);
    } catch (_) {}
    data['_status'] = r.statusCode;
    return data;
  }

  /// Le parent a-t-il un téléphone qui peut sonner ? (null = inconnu)
  static Future<int?> telephonesDuParent(
      String serverUrl, String schoolCode, String studentId) async {
    try {
      final uri = Uri.parse('$serverUrl/school/call/check').replace(
          queryParameters: {
            'school_code': schoolCode,
            'student_id': studentId
          });
      final r = await http.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final d = json.decode(r.body) as Map;
      return (d['devices'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _serveursIce() async {
    try {
      final r = await http
          .get(Uri.parse('$serverUrl/calls/ice_servers'))
          .timeout(const Duration(seconds: 12));
      final d = json.decode(r.body) as Map;
      return (d['ice_servers'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [
        {
          'urls': ['stun:stun.l.google.com:19302']
        },
      ];
    }
  }

  // ------------------------------------------------------------------
  // DÉMARRER
  // ------------------------------------------------------------------
  Future<void> demarrer() async {
    try {
      final ice = await _serveursIce();
      _micro = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
          'highpassFilter': true,
        },
        'video': false,
      });

      final pc = await createPeerConnection({
        'iceServers': ice,
        'sdpSemantics': 'unified-plan',
        'bundlePolicy': 'max-bundle',
        'rtcpMuxPolicy': 'require',
        'iceCandidatePoolSize': 2,
      });
      _pc = pc;
      for (final t in _micro!.getAudioTracks()) {
        await pc.addTrack(t, _micro!);
      }
      pc.onConnectionState = _surEtatConnexion;
      pc.onIceConnectionState = (s) {
        if (s == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          _relancerConnexion();
        }
      };
      // Le son du parent est joué automatiquement par flutter_webrtc
      // (applications natives) dès que la piste arrive.
      pc.onTrack = (e) {
        for (final t in e.streams.isNotEmpty
            ? e.streams.first.getAudioTracks()
            : <MediaStreamTrack>[]) {
          t.enabled = true;
        }
      };

      final offre = await _creerOffre();
      if (_ferme) return;

      final res = await _post('/school/call/start', {
        'student_id': studentId,
        'caller_name': callerName,
        'offer': offre,
      }, timeout: const Duration(seconds: 25));
      if (_ferme) return;
      if (res['_status'] != 200) {
        await _terminer((res['error'] ?? "Impossible de lancer l'appel")
            .toString());
        return;
      }
      final call = Map<String, dynamic>.from(res['call'] as Map);
      callId = call['call_id'] as String;
      telephonesSonnes = (res['devices_rung'] as num?)?.toInt() ?? 1;
      etat = EtatAppel.sonnerie;
      notifyListeners();
      _pollTimer =
          Timer.periodic(const Duration(milliseconds: 900), (_) => _poll());
    } on SocketException {
      await _terminer('Pas de connexion internet.');
    } on TimeoutException {
      await _terminer('Le serveur ne répond pas. Réessayez.');
    } catch (e) {
      final s = e.toString().toLowerCase();
      await _terminer(s.contains('permission') ||
              s.contains('notallowed') ||
              s.contains('audio')
          ? 'Micro inaccessible : vérifiez qu\'un micro est branché et '
              'autorisé pour EduPay.'
          : "Échec de l'appel : $e");
    }
  }

  /// Crée une offre et attend la collecte des chemins réseau (ICE) : on
  /// envoie tout en une fois, moins d'allers-retours avec le serveur.
  Future<Map<String, dynamic>> _creerOffre({bool redemarrage = false}) async {
    final pc = _pc!;
    final offre = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': false,
      if (redemarrage) 'iceRestart': true,
    });
    final sdp = ajusterOpus(offre.sdp ?? '');
    await pc.setLocalDescription(RTCSessionDescription(sdp, 'offer'));
    await _attendreCollecteIce(pc);
    final locale = await pc.getLocalDescription();
    return {'type': 'offer', 'sdp': locale?.sdp ?? sdp};
  }

  // ------------------------------------------------------------------
  // SUIVI DE L'APPEL (≈ 1 fois par seconde)
  // ------------------------------------------------------------------
  Future<void> _poll() async {
    if (_pollEnCours || _ferme || callId == null) return;
    _pollEnCours = true;
    try {
      final res = await _post('/school/call/status', {
        'call_id': callId,
        'muted': microCoupe,
        'have_answer_version': _versionReponseAppliquee,
        if (etat == EtatAppel.enCours && !_connecteSignale) 'connected': true,
      }, timeout: const Duration(seconds: 8));
      if (_ferme) return;
      if (res['_status'] == 404) {
        await _terminer('Appel terminé');
        return;
      }
      if (res['_status'] != 200) return;
      if (etat == EtatAppel.enCours) _connecteSignale = true;
      final c = Map<String, dynamic>.from(res['call'] as Map);
      parentMicroCoupe = c['parent_muted'] == true;

      final state = c['state'];
      if (state == 'ended') {
        await _terminer((c['end_label'] ?? 'Appel terminé').toString(),
            prevenirServeur: false);
        return;
      }
      if (state == 'connecting' && etat == EtatAppel.sonnerie) {
        etat = EtatAppel.connexion;
      }
      final answer = c['answer'];
      final av = (c['answer_version'] as num?)?.toInt() ?? 0;
      if (answer is Map &&
          av > _versionReponseAppliquee &&
          av == _versionOffre) {
        await _pc?.setRemoteDescription(RTCSessionDescription(
            answer['sdp'] as String?, 'answer'));
        _versionReponseAppliquee = av;
        _redemarrageEnCours = false;
      }
      notifyListeners();
    } catch (_) {
      // réseau momentané : on réessaie au prochain tour
    } finally {
      _pollEnCours = false;
    }
  }

  void _surEtatConnexion(RTCPeerConnectionState s) {
    if (_ferme) return;
    switch (s) {
      case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        _deconnexionTimer?.cancel();
        debutConversation ??= DateTime.now();
        etat = EtatAppel.enCours;
        _statsTimer ??=
            Timer.periodic(const Duration(seconds: 2), (_) => _mesurer());
        break;
      case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        if (etat == EtatAppel.enCours) etat = EtatAppel.reconnexion;
        // souvent ça revient seul en 1-2 s ; sinon on relance
        _deconnexionTimer?.cancel();
        _deconnexionTimer =
            Timer(const Duration(seconds: 3), _relancerConnexion);
        break;
      case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        if (debutConversation != null) etat = EtatAppel.reconnexion;
        _relancerConnexion();
        break;
      default:
        break;
    }
    notifyListeners();
  }

  /// Redémarrage ICE : nouvelle offre, le téléphone répond, l'audio
  /// reprend sur le nouveau réseau. Limité à 6 essais par minute.
  Future<void> _relancerConnexion() async {
    if (_ferme || _redemarrageEnCours || _pc == null) return;
    if (etat != EtatAppel.reconnexion && etat != EtatAppel.connexion) {
      final cs = _pc!.connectionState;
      if (cs == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        return;
      }
    }
    final now = DateTime.now();
    _redemarrages.removeWhere((d) => now.difference(d).inSeconds > 60);
    if (_redemarrages.length >= 6) {
      await _terminer('Connexion perdue', raison: 'failed');
      return;
    }
    _redemarrages.add(now);
    _redemarrageEnCours = true;
    try {
      final offre = await _creerOffre(redemarrage: true);
      final res = await _post('/school/call/renegotiate',
          {'call_id': callId, 'offer': offre});
      if (res['_status'] == 200) {
        _versionOffre =
            ((res['call'] as Map)['offer_version'] as num?)?.toInt() ??
                _versionOffre + 1;
      } else if (res['_status'] == 410) {
        await _terminer('Appel terminé', prevenirServeur: false);
      } else {
        _redemarrageEnCours = false;
      }
    } catch (_) {
      _redemarrageEnCours = false;
      // pas d'internet pour l'instant : nouvel essai dans 4 s
      Timer(const Duration(seconds: 4), _relancerConnexion);
    }
  }

  Future<void> _mesurer() async {
    final pc = _pc;
    if (pc == null || _ferme) return;
    try {
      final stats = await pc.getStats();
      double? rtt;
      int recus = _paquetsRecus, perdus = _paquetsPerdus;
      for (final r in stats) {
        final v = r.values;
        if (r.type == 'candidate-pair' &&
            (v['state'] == 'succeeded') &&
            v['currentRoundTripTime'] != null) {
          rtt = (v['currentRoundTripTime'] as num).toDouble();
        }
        if (r.type == 'inbound-rtp' && (v['kind'] ?? v['mediaType']) == 'audio') {
          recus = (v['packetsReceived'] as num?)?.toInt() ?? recus;
          perdus = (v['packetsLost'] as num?)?.toInt() ?? perdus;
        }
      }
      final dr = recus - _paquetsRecus, dp = perdus - _paquetsPerdus;
      _paquetsRecus = recus;
      _paquetsPerdus = perdus;
      final perte = (dr + dp) > 0 ? dp / (dr + dp) : 0.0;
      final q = qualiteDepuis(rtt, perte);
      if (q != qualite) {
        qualite = q;
        notifyListeners();
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------------
  // COMMANDES
  // ------------------------------------------------------------------
  void basculerMicro() {
    microCoupe = !microCoupe;
    for (final t in _micro?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !microCoupe;
    }
    notifyListeners();
  }

  Future<void> raccrocher() => _terminer('Appel terminé');

  Future<void> _terminer(String message,
      {bool prevenirServeur = true, String? raison}) async {
    if (_ferme) return;
    _ferme = true;
    messageFin = message;
    etat = EtatAppel.termine;
    _pollTimer?.cancel();
    _statsTimer?.cancel();
    _deconnexionTimer?.cancel();
    notifyListeners();
    if (prevenirServeur && callId != null) {
      try {
        await _post('/school/call/hangup',
            {'call_id': callId, 'reason': ?raison},
            timeout: const Duration(seconds: 8));
      } catch (_) {}
    }
    await _liberer();
  }

  Future<void> _liberer() async {
    try {
      for (final t in _micro?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await _micro?.dispose();
    } catch (_) {}
    try {
      await _pc?.close();
    } catch (_) {}
    _micro = null;
    _pc = null;
  }

  @override
  void dispose() {
    if (!_ferme) {
      unawaited(_terminer('Appel terminé'));
    }
    super.dispose();
  }
}

// ======================================================================
// Outils
// ======================================================================

Future<void> _attendreCollecteIce(RTCPeerConnection pc,
    {Duration max = const Duration(milliseconds: 3500)}) async {
  if (pc.iceGatheringState ==
      RTCIceGatheringState.RTCIceGatheringStateComplete) {
    return;
  }
  final fini = Completer<void>();
  final precedent = pc.onIceGatheringState;
  pc.onIceGatheringState = (s) {
    precedent?.call(s);
    if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
        !fini.isCompleted) {
      fini.complete();
    }
  };
  await fini.future.timeout(max, onTimeout: () {});
  pc.onIceGatheringState = precedent;
}

/// Opus : correction d'erreurs (FEC) pour les réseaux qui perdent des
/// paquets, mono, débit adapté à la voix.
String ajusterOpus(String sdp) {
  final m = RegExp(r'a=rtpmap:(\d+) opus/48000', caseSensitive: false)
      .firstMatch(sdp);
  if (m == null) return sdp;
  final pt = m.group(1)!;
  const voulus = {
    'useinbandfec': '1',
    'usedtx': '0',
    'stereo': '0',
    'maxaveragebitrate': '32000',
  };
  final lignes = sdp.split('\r\n');
  var trouve = false;
  for (var i = 0; i < lignes.length; i++) {
    if (lignes[i].startsWith('a=fmtp:$pt ')) {
      trouve = true;
      final params = <String, String>{};
      for (final p in lignes[i].substring('a=fmtp:$pt '.length).split(';')) {
        final kv = p.trim().split('=');
        if (kv.length == 2) params[kv[0]] = kv[1];
      }
      params.addAll(voulus);
      lignes[i] =
          'a=fmtp:$pt ${params.entries.map((e) => '${e.key}=${e.value}').join(';')}';
    }
  }
  if (!trouve) {
    final idx = lignes.indexWhere((l) => l.startsWith('a=rtpmap:$pt '));
    lignes.insert(idx + 1,
        'a=fmtp:$pt ${voulus.entries.map((e) => '${e.key}=${e.value}').join(';')}');
  }
  return lignes.join('\r\n');
}

QualiteAppel qualiteDepuis(double? rttSec, double perte) {
  final rtt = rttSec ?? 0;
  if (rtt < 0.35 && perte < 0.03) return QualiteAppel.bonne;
  if (rtt < 0.8 && perte < 0.10) return QualiteAppel.moyenne;
  return QualiteAppel.faible;
}
