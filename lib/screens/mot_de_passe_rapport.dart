import 'package:flutter/material.dart';
import '../frais_scolaires.dart';

// ============================================================================
// ⚡ NOUVEAU — BOÎTE DE DIALOGUE « MOT DE PASSE »
// ============================================================================
// Retourne true si le mot de passe est correct. Après 3 erreurs, l'accès est
// verrouillé pendant 60 secondes (géré par rapportPersonnalise).
// Le mot de passe est modifiable depuis la fenêtre suivante (bouton
// « Changer le mot de passe »).
// ============================================================================
class MotDePasseRapportDialog extends StatefulWidget {
  const MotDePasseRapportDialog({super.key});

  @override
  State<MotDePasseRapportDialog> createState() =>
      MotDePasseRapportDialogState();
}

class MotDePasseRapportDialogState extends State<MotDePasseRapportDialog> {
  final TextEditingController _ctrl = TextEditingController();
  bool _masque = true;
  String? _erreur;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _valider() {
    final String? erreur = rapportPersonnalise.verifierMotDePasse(_ctrl.text);
    if (erreur == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _erreur = erreur;
      _ctrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.lock_outline, color: Colors.indigo),
          SizedBox(width: 8),
          Text("Accès protégé"),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Entrez le mot de passe pour continuer."),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            autofocus: true,
            obscureText: _masque,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _valider(),
            decoration: InputDecoration(
              labelText: "Mot de passe",
              border: const OutlineInputBorder(),
              errorText: _erreur,
              errorMaxLines: 3,
              suffixIcon: IconButton(
                icon: Icon(
                    _masque ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _masque = !_masque),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text("Annuler"),
        ),
        ElevatedButton(
          onPressed: _valider,
          child: const Text("Valider"),
        ),
      ],
    );
  }
}

/// ⚡ Demande le mot de passe du rapport (celui de la fenêtre cachée de
/// « Générer un Rapport PDF »). Retourne true s'il est correct.
Future<bool> demanderMotDePasseRapport(BuildContext context) async {
  await rapportPersonnalise.charger();
  if (!context.mounted) return false;
  final bool? ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const MotDePasseRapportDialog(),
  );
  return ok == true;
}
