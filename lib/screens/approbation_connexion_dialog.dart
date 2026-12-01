import 'dart:async';

import 'package:flutter/material.dart';

import '../services/device_auth.dart';

// ====================================================================
// 🔐 CONFIRMATION PAR CHIFFRE (comme Google)
// --------------------------------------------------------------------
// Affiche en grand le chiffre tiré par le serveur. Le promoteur reçoit
// sur son téléphone « C'est vous ? » avec 3 chiffres : s'il touche celui
// affiché ici, cet ordinateur est connecté automatiquement.
//
// 🔑 Personne ne confirme en 2 minutes (téléphone perdu, promoteur
// injoignable) ? Un champ apparaît pour entrer la CLÉ DE SECOURS fournie
// par EduPay (script admin). Elle n'est acceptée qu'après les 2 minutes.
// ====================================================================

/// Résultat : (jeton, message d'erreur). Jeton non nul = approuvé.
Future<(String?, String?)> attendreApprobation(
  BuildContext context, {
  required String schoolCode,
  required ResultatConnexion demande,
}) async {
  final res = await showDialog<(String?, String?)>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ApprobationDialog(schoolCode: schoolCode, demande: demande),
  );
  return res ?? (null, 'Connexion annulée.');
}

/// Obtient un jeton pour cet appareil, en passant si besoin par la
/// confirmation du promoteur. Retourne null si tout va bien, sinon le
/// message d'erreur à afficher.
Future<String?> obtenirJetonAppareil(
  BuildContext context, {
  required String schoolCode,
  required String motDePasse,
  bool miseAJour = false,
}) async {
  final auth = DeviceAuth.instance;
  final r = await auth.connecter(
    schoolCode: schoolCode,
    motDePasse: motDePasse,
    miseAJour: miseAJour,
  );
  switch (r.statut) {
    case 'approved':
      await auth.enregistrer(r.jeton);
      return null;
    case 'unsupported':
      return null; // serveur pas encore mis à jour : on continue
    case 'pending':
      if (!context.mounted) return 'Connexion annulée.';
      final (jeton, erreur) = await attendreApprobation(context,
          schoolCode: schoolCode, demande: r);
      if (jeton != null) {
        await auth.enregistrer(jeton);
        return null;
      }
      return erreur ?? 'Connexion refusée.';
    default:
      return r.erreur ?? 'Connexion impossible.';
  }
}

class _ApprobationDialog extends StatefulWidget {
  final String schoolCode;
  final ResultatConnexion demande;
  const _ApprobationDialog({required this.schoolCode, required this.demande});

  @override
  State<_ApprobationDialog> createState() => _ApprobationDialogState();
}

class _ApprobationDialogState extends State<_ApprobationDialog> {
  Timer? _minuteur;
  late int _restant;
  bool _verification = false;
  bool _fini = false;

  // 🔑 Mode « clé de secours » (après les 2 minutes sans réponse).
  bool _secours = false;
  bool _envoiCle = false;
  String? _erreurCle;
  final _cleCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _restant = widget.demande.expireDans;
    _minuteur = Timer.periodic(const Duration(seconds: 1), (_) => _tic());
  }

  @override
  void dispose() {
    _minuteur?.cancel();
    _cleCtrl.dispose();
    super.dispose();
  }

  void _passerEnSecours() {
    if (_fini || _secours) return;
    _minuteur?.cancel();
    setState(() => _secours = true);
  }

  Future<void> _validerCle() async {
    final cle = _cleCtrl.text.trim();
    if (cle.isEmpty || _envoiCle) return;
    setState(() {
      _envoiCle = true;
      _erreurCle = null;
    });
    final (jeton, erreur) = await DeviceAuth.instance.utiliserCleSecours(
      schoolCode: widget.schoolCode,
      requestId: widget.demande.requestId ?? '',
      pollToken: widget.demande.pollToken ?? '',
      cle: cle,
    );
    if (!mounted) return;
    if (jeton != null) {
      _fermer(jeton, null);
      return;
    }
    setState(() {
      _envoiCle = false;
      _erreurCle = erreur;
    });
  }

  void _fermer(String? jeton, String? erreur) {
    if (_fini || !mounted) return;
    _fini = true;
    _minuteur?.cancel();
    Navigator.of(context).pop((jeton, erreur));
  }

  Future<void> _tic() async {
    if (_fini) return;
    setState(() => _restant--);
    if (_restant <= 0) {
      _passerEnSecours();
      return;
    }
    // Interroge le serveur toutes les 2 secondes.
    if (_restant % 2 != 0 || _verification) return;
    _verification = true;
    final (statut, jeton) = await DeviceAuth.instance.etatDemande(
      schoolCode: widget.schoolCode,
      requestId: widget.demande.requestId ?? '',
      pollToken: widget.demande.pollToken ?? '',
    );
    _verification = false;
    switch (statut) {
      case 'approved':
        _fermer(jeton, jeton == null ? 'Réponse incomplète du serveur.' : null);
      case 'denied':
        _fermer(null,
            'Connexion refusée depuis le téléphone du promoteur.');
      case 'expired':
        _passerEnSecours();
      case 'approved_already':
        _fermer(null, 'Demande expirée. Réessayez.');
    }
  }

  Widget _vueSecours(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.key, size: 40, color: Colors.orange),
      title: const Text('Personne n\'a confirmé'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "La connexion n'a pas été confirmée dans les 2 minutes.\n\n"
              'Si le téléphone a été perdu ou que personne ne peut '
              'confirmer, entrez la clé de secours fournie par EduPay. '
              'Sinon, fermez et recommencez la connexion.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _cleCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Clé de secours',
                hintText: 'XXXX-XXXX-XXXX-XXXX',
                prefixIcon: const Icon(Icons.vpn_key),
                border: const OutlineInputBorder(),
                errorText: _erreurCle,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _validerCle(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _envoiCle
              ? null
              : () => _fermer(null, "Connexion non confirmée. "
                  'Recommencez ou utilisez une clé de secours.'),
          child: const Text('Fermer'),
        ),
        FilledButton(
          onPressed: _envoiCle ? null : _validerCle,
          child: _envoiCle
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Valider la clé'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_secours) return _vueSecours(context);
    final cs = Theme.of(context).colorScheme;
    final secondes = _restant.clamp(0, 999);
    return AlertDialog(
      icon: Icon(Icons.phonelink_lock, size: 40, color: cs.primary),
      title: const Text('Confirmez sur le téléphone du promoteur'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "Pour protéger l'école, cette connexion doit être confirmée. "
              "Le promoteur vient de recevoir une notification : il doit "
              'toucher ce chiffre sur son téléphone.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                '${widget.demande.chiffre ?? '--'}',
                style: TextStyle(
                  fontSize: 56,
                  fontWeight: FontWeight.bold,
                  color: cs.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(height: 20),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text('En attente… $secondes s',
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _fermer(null, 'Connexion annulée.'),
          child: const Text('Annuler'),
        ),
      ],
    );
  }
}
