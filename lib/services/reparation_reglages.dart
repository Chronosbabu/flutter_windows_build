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
      final dir = await getApplicationSupportDirectory();
      await verifierDossier(dir);
      await recupererDossierRenomme(dir);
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

  /// Nom du dossier de réglages utilisé par erreur par la version du
  /// 2026-12-16 (nom du programme Windows changé en « EduPay School RDC ») :
  /// les écoles mises à jour se retrouvaient sans code d'école ni montants
  /// du rapport. Le nom est revenu à « c_schollapp ».
  static const String dossierRenomme = 'EduPay School RDC';

  /// Récupère les réglages enregistrés dans le dossier [dossierRenomme]
  /// (voisin de [dir]) : chaque réglage absent ici y est repris ; ceux qui
  /// existent déjà ici (les plus anciens, les bons) sont gardés, sauf le
  /// jeton d'appareil, pris du dossier renommé (le plus récent donné par le
  /// serveur). Le fichier repris est ensuite renommé « .recupere_... » pour
  /// ne pas être repris deux fois (jamais supprimé).
  @visibleForTesting
  static Future<void> recupererDossierRenomme(Directory dir) async {
    try {
      final sep = Platform.pathSeparator;
      final autre = File(
          '${dir.parent.path}$sep$dossierRenomme$sep$_nom.json');
      if (dir.path.endsWith(dossierRenomme)) return;
      final Map<String, Object?>? reprise = await _lireValide(autre);
      if (reprise == null || reprise.isEmpty) return;

      final fichier = File('${dir.path}$sep$_nom.json');
      final Map<String, Object?> actuel =
          await _lireValide(fichier) ?? <String, Object?>{};
      final Map<String, Object?> fusion = Map<String, Object?>.from(actuel);
      int repris = 0;
      reprise.forEach((cle, valeur) {
        final bool jeton = cle == 'flutter.deviceToken';
        if (!fusion.containsKey(cle) || (jeton && valeur != null)) {
          if (fusion[cle] != valeur) repris++;
          fusion[cle] = valeur;
        }
      });
      if (!await dir.exists()) await dir.create(recursive: true);
      if (repris > 0) await _ecrire(fichier, fusion);

      final horodatage =
          DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
      await autre.rename(
          '${autre.parent.path}$sep$_nom.recupere_$horodatage.json');
      if (repris > 0) {
        dernierMessage = 'Réglages de l\'école récupérés après la mise à jour.';
      }
    } catch (e) {
      debugPrint('ReparationReglages (dossier renommé) : $e');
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
