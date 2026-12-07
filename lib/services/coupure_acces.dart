import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';

// ============================================================================
// ⛔ COUPURE DE L'ACCÈS À LA GESTION (décidée par l'administrateur EduPay)
// ============================================================================
// L'administrateur peut couper l'accès d'une école à la gestion depuis
// l'application « EduPay Admin », puis le rétablir.
//
//   - Dès que l'ordinateur est en ligne, l'état est vérifié auprès du
//     serveur (/school/access_status) : au démarrage, toutes les
//     [intervalle] secondes, et quand l'application revient au premier
//     plan. Toute réponse du serveur marquée « X-Access-Cut: 1 » coupe
//     aussi immédiatement l'accès (voir AuthHttpClient).
//   - La coupure est retenue sur l'ordinateur : même redémarrée sans
//     internet, l'application n'affiche que le message de coupure.
//   - Quand l'administrateur rétablit l'accès, l'écran disparaît tout seul
//     à la vérification suivante, et l'école retrouve sa gestion là où
//     elle l'avait laissée.
// ============================================================================

const String messageCoupure = "Votre connexion à la gestion a été coupée, "
    "veuillez contacter l'administrateur EduPay.";

class CoupureAcces extends ChangeNotifier with WidgetsBindingObserver {
  CoupureAcces._();

  static final CoupureAcces instance = CoupureAcces._();

  static const String _serveur = 'https://jsinf.onrender.com';
  static const String _cle = 'coupure_acces_code_ecole';
  static const Duration intervalle = Duration(seconds: 10);

  /// Code de l'école coupée connue sur cet ordinateur (null = accès normal).
  String? _codeCoupe;

  /// Code de l'école actuellement connectée (fourni par [GardeCoupure]).
  String? Function() codeEcole = () => null;

  /// Désactivé seulement dans les tests (pas d'appel réseau).
  @visibleForTesting
  static bool verificationsAuto = true;

  Timer? _minuteur;
  bool _enCours = false;
  bool _demarre = false;

  String? get _codeActuel {
    final c = codeEcole()?.trim().toUpperCase();
    return (c == null || c.isEmpty) ? null : c;
  }

  /// Vrai si la gestion doit être bloquée sur cet ordinateur.
  /// Si aucune école n'est connectée (écran de connexion), la coupure
  /// connue s'applique aussi : l'ordinateur reste bloqué.
  bool get estCoupee {
    final coupe = _codeCoupe;
    if (coupe == null) return false;
    final actuel = _codeActuel;
    return actuel == null || actuel == coupe;
  }

  /// Lit la coupure retenue sur l'ordinateur (avant le premier écran).
  Future<void> charger() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final c = prefs.getString(_cle);
      _codeCoupe = (c == null || c.isEmpty) ? null : c.toUpperCase();
    } catch (_) {}
  }

  /// Lance les vérifications automatiques (une seule fois).
  void demarrer() {
    if (_demarre || !verificationsAuto) return;
    _demarre = true;
    WidgetsBinding.instance.addObserver(this);
    _minuteur = Timer.periodic(intervalle, (_) => verifier());
    verifier();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) verifier();
  }

  /// Demande l'état au serveur. Sans internet : rien ne change, l'état
  /// retenu sur l'ordinateur reste appliqué.
  Future<void> verifier() async {
    final code = _codeActuel ?? _codeCoupe;
    if (code == null || _enCours) return;
    _enCours = true;
    try {
      final r = await http
          .get(Uri.parse('$_serveur/school/access_status'
              '?school_code=${Uri.encodeQueryComponent(code)}'))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 200) {
        final data = jsonDecode(r.body);
        if (data is Map && data['access_cut'] is bool) {
          await appliquer(code, data['access_cut'] as bool);
        }
      }
    } catch (_) {
      // hors ligne ou serveur injoignable : on réessaiera.
    } finally {
      _enCours = false;
    }
  }

  /// Applique un état reçu du serveur pour l'école [code].
  Future<void> appliquer(String code, bool coupe) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty) return;
    if (coupe) {
      if (_codeCoupe == c) return;
      _codeCoupe = c;
    } else {
      if (_codeCoupe != c) return;
      _codeCoupe = null;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_codeCoupe == null) {
        await prefs.remove(_cle);
      } else {
        await prefs.setString(_cle, _codeCoupe!);
      }
    } catch (_) {}
    notifyListeners();
  }

  /// Le serveur a refusé une requête parce que l'accès est coupé
  /// (en-tête X-Access-Cut: 1).
  void signalerRefusServeur(Uri url) {
    final code = url.queryParameters['school_code'] ?? _codeActuel;
    if (code != null && code.trim().isNotEmpty) appliquer(code, true);
  }

  @override
  void dispose() {
    _minuteur?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// Enveloppe toute l'application : si l'accès est coupé, seul le message
/// de coupure est visible et utilisable. L'application reste chargée
/// derrière (sans pouvoir être touchée) pour reprendre exactement où elle
/// en était quand l'accès est rétabli.
class GardeCoupure extends StatefulWidget {
  const GardeCoupure({super.key, required this.child});
  final Widget child;

  @override
  State<GardeCoupure> createState() => _GardeCoupureState();
}

class _GardeCoupureState extends State<GardeCoupure> {
  final CoupureAcces _service = CoupureAcces.instance;
  AppState? _appState;
  String? _dernierCode;

  @override
  void initState() {
    super.initState();
    _service.demarrer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appState = Provider.of<AppState>(context);
    _appState = appState;
    _service.codeEcole = () => _appState?.schoolCode;
    // Nouvelle école connectée : vérification immédiate.
    final code = appState.schoolCode;
    if (code != _dernierCode) {
      _dernierCode = code;
      if (code != null && code.isNotEmpty) _service.verifier();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _service,
      builder: (context, child) {
        final coupee = _service.estCoupee;
        if (coupee) FocusManager.instance.primaryFocus?.unfocus();
        return Stack(fit: StackFit.expand, children: [
          Offstage(
            offstage: coupee,
            child: TickerMode(
              enabled: !coupee,
              child: ExcludeFocus(
                excluding: coupee,
                child: IgnorePointer(ignoring: coupee, child: child!),
              ),
            ),
          ),
          if (coupee) const EcranCoupure(),
        ]);
      },
      child: widget.child,
    );
  }
}

/// Le seul écran visible quand l'accès est coupé.
class EcranCoupure extends StatelessWidget {
  const EcranCoupure({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  padding: const EdgeInsets.all(26),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.lock, size: 64, color: Colors.red.shade700),
                ),
                const SizedBox(height: 28),
                Text(
                  messageCoupure,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface,
                        height: 1.4,
                      ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
