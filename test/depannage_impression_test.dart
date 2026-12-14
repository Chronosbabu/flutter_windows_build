import 'dart:convert';

import 'package:c_schollapp/services/depannage_impression.dart';
import 'package:c_schollapp/services/epson_printer_service.dart';
import 'package:flutter_test/flutter_test.dart';

const imp = 'EPSON TM-T20III Receipt';
final t0 = DateTime.parse('2026-12-14T09:00:00+01:00');

TravailImpression job(int id, {int masque = 0, int ageS = 5, int pages = 0, String nom = 'NOM'}) =>
    TravailImpression(
        id: id,
        document: 'Recu EduPay - $nom $id - Septembre',
        masque: masque,
        soumis: t0.subtract(Duration(seconds: ageS)),
        pages: pages);

EtatImpression etat(List<TravailImpression> travaux,
        {String spouleur = 'Running',
        bool trouvee = true,
        String statut = 'Normal',
        bool horsLigne = false,
        int etatErreur = 2,
        int autres = 0,
        Duration decalage = Duration.zero}) =>
    EtatImpression(
      spouleur: spouleur,
      imprimante: imp,
      imprimanteTrouvee: trouvee,
      statutImprimante: statut,
      horsLigne: horsLigne,
      etatErreur: etatErreur,
      travaux: travaux,
      travauxAutres: autres,
      lueLe: t0.add(decalage),
    );

void main() {
  group('Diagnostic', () {
    test('DI-1 : un reçu bloqué en erreur devant 43 autres → retirer CE reçu seulement', () {
      final l = [job(1, masque: StatutTravail.erreur | StatutTravail.impression, ageS: 600),
        for (var i = 2; i <= 44; i++) job(i, ageS: 500 - i)];
      final d = diagnostiquer(etat(l), etat(l, decalage: const Duration(seconds: 8)));
      expect(d.action, ActionReparation.annulerTravail);
      expect(d.travail!.id, 1);
      expect(d.nbEnAttente, 44);
      expect(d.cause, contains('43 autre(s)'));
    });

    test('DI-2 : « Normal » mais rien ne bouge depuis 10 min → bloqué', () {
      final l = [job(7, masque: StatutTravail.impression, ageS: 600), job(8, ageS: 300)];
      final d = diagnostiquer(etat(l), etat(l));
      expect(d.action, ActionReparation.annulerTravail);
      expect(d.travail!.id, 7);
    });

    test('DI-3 : reçu récent (20 s) sans erreur → patienter, rien retiré', () {
      final l = [job(3, masque: StatutTravail.impression, ageS: 20)];
      final d = diagnostiquer(etat(l), etat(l));
      expect(d.action, ActionReparation.patienter);
      expect(d.bloque, isFalse);
    });

    test('DI-4 : la file avance pendant l\'analyse → aucune action', () {
      final avant = etat([job(1, ageS: 600), job(2, ageS: 590), job(3, ageS: 580)]);
      final apres = etat([job(3, ageS: 580)]);
      final d = diagnostiquer(avant, apres);
      expect(d.action, ActionReparation.aucune);
      expect(d.nbPartis, 2);
    });

    test('DI-5 : service d\'impression arrêté → démarrer le service', () {
      final d = diagnostiquer(etat([], spouleur: 'Stopped'), etat([], spouleur: 'Stopped'));
      expect(d.action, ActionReparation.demarrerSpouleur);
    });

    test('DI-6 : service qui ne répond plus → redémarrage sans retirer de reçu', () {
      final e = EtatImpression.echec(imp, 'délai', delaiDepasse: true);
      final d = diagnostiquer(e, e);
      expect(d.action, ActionReparation.redemarrerSpouleur);
      expect(d.travail, isNull);
    });

    test('DI-7 : imprimante débranchée / hors ligne → vérifier l\'imprimante, rien retiré', () {
      final l = [job(1, masque: StatutTravail.horsLigne, ageS: 600), job(2)];
      final d = diagnostiquer(etat(l, horsLigne: true), etat(l, horsLigne: true));
      expect(d.action, ActionReparation.verifierImprimante);
      expect(d.cause, contains('hors ligne'));
    });

    test('DI-8 : plus de papier → vérifier l\'imprimante', () {
      final l = [job(1, ageS: 600)];
      final d = diagnostiquer(etat(l, etatErreur: 4), etat(l, etatErreur: 4));
      expect(d.action, ActionReparation.verifierImprimante);
      expect(d.cause, contains('papier'));
    });

    test('DI-9 : imprimante introuvable (réinstallée sous un autre nom)', () {
      final d = diagnostiquer(etat([], trouvee: false), etat([], trouvee: false));
      expect(d.action, ActionReparation.choisirImprimante);
    });

    test('DI-10 : imprimante en pause → la remettre en marche', () {
      final l = [job(1, ageS: 600)];
      final d = diagnostiquer(etat(l, statut: 'Paused'), etat(l, statut: 'Paused'));
      expect(d.action, ActionReparation.reprendreImprimante);
    });

    test('DI-11 : reçu coincé « en suppression » → redémarrage en retirant CE reçu', () {
      final l = [job(5, masque: StatutTravail.suppression, ageS: 300), job(6)];
      final d = diagnostiquer(etat(l), etat(l));
      expect(d.action, ActionReparation.redemarrerSpouleur);
      expect(d.travail!.id, 5);
    });

    test('DI-12 : reçu en pause → le remettre en route (pas le supprimer)', () {
      final l = [job(5, masque: StatutTravail.pause, ageS: 300)];
      final d = diagnostiquer(etat(l), etat(l));
      expect(d.action, ActionReparation.reprendreTravail);
    });

    test('DI-13 : travaux « conservés » (Retained) ne comptent pas comme bloqués', () {
      final l = [job(1, masque: StatutTravail.conserve | StatutTravail.imprime, ageS: 9000)];
      final d = diagnostiquer(etat(l), etat(l));
      expect(d.action, ActionReparation.aucune);
      expect(etat(l).nbConserves, 1);
    });

    test('DI-14 : le reçu bloquant est le plus ancien, pas le premier numéro lu', () {
      final l = [job(20, ageS: 100), job(9, masque: StatutTravail.erreur, ageS: 900)];
      final d = diagnostiquer(etat(l), etat(l));
      expect(d.travail!.id, 9);
    });

    test('DI-15 : pages qui avancent sur le reçu en tête → pas bloqué', () {
      final avant = etat([job(1, ageS: 600, pages: 0)]);
      final apres = etat([job(1, ageS: 600, pages: 1)]);
      expect(diagnostiquer(avant, apres).action, ActionReparation.aucune);
    });
  });

  group('Lecture et sécurité', () {
    test('LE-1 : JSON de PowerShell (un seul travail non mis en liste)', () {
      final j = jsonDecode('{"spouleur":"Running","imprimanteTrouvee":true,'
          '"statutImprimante":"Normal","horsLigne":false,"etatErreur":2,'
          '"travaux":{"id":12,"document":"Recu EduPay - KABILA - Mars",'
          '"statut":"Error, Printing","masque":18,'
          '"soumis":"2026-12-14T08:50:00.0000000+01:00","pages":0,"taille":900},'
          '"travauxAutres":3,"imprimantes":"EPSON","maintenant":"2026-12-14T09:00:00+01:00"}');
      final e = EtatImpression.fromJson(j, imp);
      expect(e.travaux.single.id, 12);
      expect(e.travaux.single.enErreur, isTrue);
      expect(e.travaux.single.nomLisible, 'KABILA - Mars');
      expect(e.travauxAutres, 3);
      expect(e.imprimantes, ['EPSON']);
    });

    test('SE-1 : le nom de l\'imprimante ne peut pas sortir de sa chaîne PowerShell', () {
      expect(psTexte("a'; Remove-Item C:\\ -Recurse; '"),
          "'a''; Remove-Item C:\\ -Recurse; '''");
      expect(psTexte('x\ny'), "'x y'");
    });

    test('SE-2 : le script de lecture ne contient aucune commande de modification', () {
      final s = scriptLecture(imp).toLowerCase();
      for (final interdit in ['remove-', 'delete(', 'stop-', 'restart-', 'set-service']) {
        expect(s.contains(interdit), isFalse, reason: interdit);
      }
    });

    test('SE-3 : le redémarrage ne supprime que les fichiers du reçu choisi', () {
      final s = scriptRedemarrerSpouleur(imp, [42], r'C:\t\r.json');
      expect(s, contains(r'$ids = @(42)'));
      expect(s.contains('*.SPL'), isFalse);
      expect(s.contains('*.SHD'), isFalse);
      final sans = scriptRedemarrerSpouleur(imp, [], r'C:\t\r.json');
      expect(sans, contains(r'$ids = @()'));
    });

    test('SE-4 : le retrait revérifie le nom du document', () {
      final s = scriptAnnulerTravail(imp, 12, 'Recu EduPay - A - Mars');
      expect(s, contains("'Recu EduPay - A - Mars'"));
      expect(s, contains("'12'"));
    });

    test('NO-1 : nom des reçus dans Windows (commence toujours par « Recu EduPay »)', () {
      expect(EscPosPrinterService.nomDocumentRecu('KABILA Joseph', 'Mars'),
          'Recu EduPay - KABILA Joseph - Mars');
      expect(EscPosPrinterService.nomDocumentRecu(''), 'Recu EduPay');
      expect(EscPosPrinterService.nomDocumentRecu('A\nB'), 'Recu EduPay - A B');
      expect(EscPosPrinterService.nomDocumentRecu('x' * 300).length, 120);
    });
  });
}
