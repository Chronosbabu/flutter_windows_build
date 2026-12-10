import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 🛠️ Réparation du fichier des réglages (Windows et Linux).
///
/// Sur ordinateur, les réglages de l'application (code de l'école,
/// session, imprimante, jeton d'appareil…) sont dans un seul fichier :
///   %APPDATA%\com.example\c_schollapp\shared_preferences.json
///
/// Une coupure de courant ou un arrêt brutal pendant son écriture peut le
/// laisser abîmé (vide de sens, rempli de caractères nuls, coupé au
/// milieu). La lecture échoue alors et l'application restait bloquée sur
/// le rond de chargement au démarrage.
///
/// Au démarrage, AVANT toute lecture des réglages :
///   1. le fichier est vérifié ;
///   2. s'il est bon, une copie de secours en est faite ;
///   3. s'il est abîmé, il est mis de côté (jamais supprimé), puis :
///        - réparé s'il ne s'agit que de caractères nuls autour ;
///        - sinon remplacé par la dernière copie de secours bonne ;
///        - sinon l'application démarre sans réglages (écran de
///          connexion). Les élèves et les paiements ne sont pas dans ce
///          fichier : ils ne sont pas touchés.
///
/// Les données de l'école (dossier Documents) ne sont jamais modifiées ici.
class ReparationReglages {
  ReparationReglages._();

  static const String _nom = 'shared_preferences';

  /// Message lisible si une réparation a eu lieu à ce démarrage (null sinon).
  static String? dernierMessage;

  static Future<void> verifier() async {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return;
    try {
      await verifierDossier(await getApplicationSupportDirectory());
    } catch (e) {
      // Ne jamais empêcher le démarrage.
      debugPrint('ReparationReglages : $e');
    }
  }

  /// Vérifie / répare le fichier des réglages du dossier [dir].
  @visibleForTesting
  static Future<void> verifierDossier(Directory dir) async {
    try {
      final fichier = File('${dir.path}${Platform.pathSeparator}$_nom.json');
      final secours =
          File('${dir.path}${Platform.pathSeparator}$_nom.secours.json');

      if (!await fichier.exists()) {
        // Fichier disparu : on reprend la copie de secours si elle existe.
        final copie = await _lireValide(secours);
        if (copie != null) {
          await _ecrire(fichier, copie);
          dernierMessage = 'Réglages restaurés depuis la copie de secours.';
        }
        return;
      }

      final bon = await _lireValide(fichier);
      if (bon != null) {
        // Fichier sain : on rafraîchit la copie de secours.
        try {
          await _ecrire(secours, bon);
        } catch (_) {}
        return;
      }

      // ⚠️ Fichier abîmé : on le met de côté, sans le supprimer.
      final horodatage =
          DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
      final misDeCote = File(
          '${dir.path}${Platform.pathSeparator}$_nom.abime_$horodatage.json');
      final List<int> octets = await fichier.readAsBytes();
      await misDeCote.writeAsBytes(octets, flush: true);

      // a) Réparable : seulement des caractères nuls / espaces autour.
      final repare = _essayerReparer(octets);
      if (repare != null) {
        await _ecrire(fichier, repare);
        dernierMessage = 'Réglages abîmés réparés automatiquement.';
        return;
      }

      // b) Copie de secours valide.
      final copie = await _lireValide(secours);
      if (copie != null) {
        await _ecrire(fichier, copie);
        dernierMessage =
            'Réglages abîmés remplacés par la dernière copie de secours.';
        return;
      }

      // c) Rien à récupérer : on repart de réglages vides.
      await _ecrire(fichier, <String, Object?>{});
      dernierMessage = 'Réglages abîmés : reconnexion de l\'école nécessaire.';
    } catch (e) {
      // Ne jamais empêcher le démarrage.
      debugPrint('ReparationReglages : $e');
    }
  }

  /// Lit un fichier de réglages ; retourne son contenu s'il est valide.
  static Future<Map<String, Object?>?> _lireValide(File f) async {
    try {
      if (!await f.exists()) return null;
      final octets = await f.readAsBytes();
      // Fichier vide = écriture interrompue : considéré comme abîmé
      // (l'application écrit toujours au moins « {} »).
      if (octets.isEmpty) return null;
      final data = json.decode(utf8.decode(octets));
      if (data is Map) return data.cast<String, Object?>();
      return null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, Object?>? _essayerReparer(List<int> octets) {
    try {
      final texte = utf8
          .decode(octets, allowMalformed: true)
          .replaceAll('\u0000', '')
          .replaceAll('�', '')
          .trim();
      if (texte.isEmpty) return null;
      final data = json.decode(texte);
      if (data is Map) return data.cast<String, Object?>();
    } catch (_) {}
    return null;
  }

  /// Écriture sûre : fichier temporaire puis remplacement.
  static Future<void> _ecrire(File cible, Map<String, Object?> data) async {
    final tmp = File('${cible.path}.tmp');
    await tmp.writeAsString(json.encode(data), flush: true);
    try {
      if (await cible.exists()) await cible.delete();
    } catch (_) {}
    await tmp.rename(cible.path);
  }
}
