import 'coupure_acces.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ====================================================================
// 🔐 APPAREIL DE CONFIANCE
// --------------------------------------------------------------------
// Chaque ordinateur connecté reçoit du serveur un « jeton d'appareil »
// secret. [AuthHttpClient] l'ajoute AUTOMATIQUEMENT (en-tête
// X-Device-Token) à toutes les requêtes vers le serveur EduPay : aucun
// appel http existant n'a besoin d'être modifié (voir main.dart,
// http.runWithClient).
//
// Sur un nouvel ordinateur, la connexion doit être confirmée depuis le
// téléphone du promoteur (chiffre à toucher) : voir
// approbation_connexion_dialog.dart.
// ====================================================================

const String _serveurAuth = 'https://jsinf.onrender.com';
const String _hoteServeur = 'jsinf.onrender.com';
const String _cleJeton = 'deviceToken';

/// Réponse de /auth/login.
class ResultatConnexion {
  /// 'approved', 'pending', 'error' ou 'unsupported' (serveur pas encore
  /// mis à jour : on continue sans jeton).
  final String statut;
  final String? jeton;
  final String? requestId;
  final String? pollToken;
  final int? chiffre;
  final int expireDans;
  final String? erreur;

  const ResultatConnexion({
    required this.statut,
    this.jeton,
    this.requestId,
    this.pollToken,
    this.chiffre,
    this.expireDans = 120,
    this.erreur,
  });
}

class DeviceAuth {
  DeviceAuth._();
  static final DeviceAuth instance = DeviceAuth._();

  String? jeton;

  /// Appelé quand le serveur signale que cet appareil a été déconnecté
  /// (par le promoteur ou l'administrateur).
  void Function()? surRevocation;
  bool _revocationEnCours = false;

  Future<void> charger() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      jeton = prefs.getString(_cleJeton);
    } catch (_) {}
  }

  Future<void> enregistrer(String? nouveau) async {
    if (nouveau == null || nouveau.isEmpty) return;
    jeton = nouveau;
    _revocationEnCours = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cleJeton, nouveau);
  }

  Future<void> effacer() async {
    jeton = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cleJeton);
  }

  static String nomAppareil() {
    try {
      final h = Platform.localHostname.trim();
      if (h.isNotEmpty) return h;
    } catch (_) {}
    return 'Ordinateur';
  }

  static String plateforme() {
    try {
      if (Platform.isWindows) return 'windows';
      if (Platform.isMacOS) return 'macos';
      if (Platform.isLinux) return 'linux';
      if (Platform.isAndroid) return 'android';
      if (Platform.isIOS) return 'ios';
    } catch (_) {}
    return 'inconnu';
  }

  /// Demande un jeton pour cet appareil. [miseAJour] = session déjà
  /// ouverte avant cette version (le serveur peut l'accepter sans
  /// confirmation pendant la période de transition).
  Future<ResultatConnexion> connecter({
    required String schoolCode,
    required String motDePasse,
    String role = 'ecole',
    bool miseAJour = false,
  }) async {
    try {
      final r = await http
          .post(
            Uri.parse('$_serveurAuth/auth/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'school_code': schoolCode,
              'password': motDePasse,
              'role': role,
              'device_name': nomAppareil(),
              'platform': plateforme(),
              'upgrade': miseAJour,
            }),
          )
          .timeout(const Duration(seconds: 40));
      Map<String, dynamic> data = {};
      try {
        data = Map<String, dynamic>.from(jsonDecode(r.body));
      } catch (_) {
        // Route absente (serveur pas encore mis à jour) → page HTML 404.
        if (r.statusCode == 404) {
          return const ResultatConnexion(statut: 'unsupported');
        }
      }
      if (r.statusCode == 200 && data['status'] == 'approved') {
        return ResultatConnexion(
            statut: 'approved', jeton: data['device_token'] as String?);
      }
      if (r.statusCode == 200 && data['status'] == 'pending') {
        return ResultatConnexion(
          statut: 'pending',
          requestId: data['request_id'] as String?,
          pollToken: data['poll_token'] as String?,
          chiffre: (data['number'] as num?)?.toInt(),
          expireDans: (data['expires_in'] as num?)?.toInt() ?? 120,
        );
      }
      return ResultatConnexion(
        statut: 'error',
        erreur: (data['error'] as String?) ??
            'Erreur serveur (statut ${r.statusCode})',
      );
    } catch (e) {
      return ResultatConnexion(
          statut: 'error', erreur: 'Connexion impossible : $e');
    }
  }

  /// État d'une demande : 'pending', 'approved' (avec jeton), 'denied',
  /// 'expired' ou 'network' (pas de réponse, on réessaie).
  Future<(String, String?)> etatDemande({
    required String schoolCode,
    required String requestId,
    required String pollToken,
  }) async {
    try {
      final uri = Uri.parse('$_serveurAuth/auth/status').replace(
          queryParameters: {
            'school_code': schoolCode,
            'request_id': requestId,
            'poll_token': pollToken,
          });
      final r = await http.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return ('network', null);
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      return (
        (data['status'] as String?) ?? 'expired',
        data['device_token'] as String?
      );
    } catch (_) {
      return ('network', null);
    }
  }

  /// 🔑 Clé de secours (fournie par EduPay) entrée APRÈS les 2 minutes
  /// sans confirmation. Retourne (jeton, erreur).
  Future<(String?, String?)> utiliserCleSecours({
    required String schoolCode,
    required String requestId,
    required String pollToken,
    required String cle,
  }) async {
    try {
      final r = await http
          .post(
            Uri.parse('$_serveurAuth/auth/redeem'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'school_code': schoolCode,
              'request_id': requestId,
              'poll_token': pollToken,
              'key': cle,
            }),
          )
          .timeout(const Duration(seconds: 30));
      Map<String, dynamic> data = {};
      try {
        data = Map<String, dynamic>.from(jsonDecode(r.body));
      } catch (_) {}
      if (r.statusCode == 200 && data['device_token'] != null) {
        return (data['device_token'] as String, null);
      }
      return (
        null,
        (data['error'] as String?) ?? 'Erreur serveur (statut ${r.statusCode})'
      );
    } catch (e) {
      return (null, 'Connexion impossible : $e');
    }
  }

  /// Retire cet appareil de la liste côté serveur (déconnexion volontaire).
  Future<void> deconnecterServeur() async {
    if (jeton == null) return;
    try {
      await http
          .post(Uri.parse('$_serveurAuth/auth/logout'))
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  void _signalerRevocation() {
    if (_revocationEnCours) return;
    _revocationEnCours = true;
    jeton = null;
    effacer();
    surRevocation?.call();
  }
}

/// Client http utilisé par TOUTE l'application (http.runWithClient) :
/// ajoute le jeton d'appareil aux requêtes vers le serveur EduPay et
/// détecte un appareil déconnecté à distance.
class AuthHttpClient extends http.BaseClient {
  // IOClient directement : http.Client() renverrait ce même client
  // (zone runWithClient) → boucle infinie.
  final http.Client _interne = IOClient();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final auth = DeviceAuth.instance;
    final jeton = auth.jeton;
    final versServeur = request.url.host == _hoteServeur;
    final avecJeton = versServeur && jeton != null && jeton.isNotEmpty;
    if (avecJeton) request.headers['X-Device-Token'] = jeton;
    final reponse = await _interne.send(request);
    // ⛔ Le serveur refuse parce que l'administrateur a coupé l'accès de
    // l'école : la gestion se bloque tout de suite.
    if (versServeur && reponse.headers['x-access-cut'] == '1') {
      CoupureAcces.instance.signalerRefusServeur(request.url);
    }
    if (avecJeton &&
        reponse.statusCode == 401 &&
        reponse.headers['x-device-auth'] == 'revoked' &&
        auth.jeton == jeton) {
      auth._signalerRevocation();
    }
    return reponse;
  }

  @override
  void close() => _interne.close();
}
