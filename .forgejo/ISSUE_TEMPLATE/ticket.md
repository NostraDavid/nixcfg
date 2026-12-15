---
name: Algemene taak
about: Leg één concreet resultaat vast waarvoor geen specifieker sjabloon past.
---

<!--
Geef het resultaat een herkenbare titel, bijvoorbeeld: Toon de datum van de laatste import.
Alleen Doel en Acceptatiecriteria zijn verplicht. Neem alleen relevante
optionele koppen uit de opmerkingen over. Zie .forgejo/README.md.

## Context
Wat gebeurt er nu, wie ondervindt daar hinder van en wat is het gevolg?
-->

## Doel

<!--
Beschrijf het beoogde resultaat, ook voor iemand die het gesprek niet kent.
Bijvoorbeeld: Als beheerder wil ik zien wanneer de laatste import slaagde,
zodat ik verouderde gegevens herken. Een technisch eindresultaat volstaat ook.
-->

<!--
## Afbakening
Benoem wat je verandert en wat uitdrukkelijk buiten dit ticket valt.

## Randvoorwaarden
Welke toegang, gegevens of besluiten moeten vooraf beschikbaar zijn?

## Afhankelijkheden
Welke externe afhankelijkheid blokkeert de start en welke heeft alleen invloed?
Leg blokkades tussen tickets vast in Forgejo, niet ook in de tekst.

## Invarianten
Wat moet tijdens én na de wijziging waar blijven?
-->

## Acceptatiecriteria

<!--
Geef elke toetsbare eis een eigen selectievakje. Beschrijf het resultaat,
niet de test. Denk ook aan grensgevallen, fouten en compatibiliteit.
- [ ] Na een mislukte import blijft de datum van de laatste geslaagde import staan.
-->

<!--
## Technische overwegingen
Onderscheid vaststaande besluiten en beperkingen van voorkeuren. Benoem zo
nodig welke implementatiekeuzes de uitvoerder zelf mag maken.

## Testen en verificatie
Beschrijf per controle wat je aantoont, met welke invoer, hoe en met welk
verwacht resultaat. Kies alleen methoden die onderscheidend bewijs leveren.
- [ ] Importeer op 3 mei een geldig en op 4 mei een ongeldig bestand.
      Controleer na de fout dat het overzicht nog 3 mei toont.

Keuzelijst:
- Statische analyse: linting, typecontrole, broncodeanalyse en afhankelijkheidsanalyse.
- Functionele tests: unit-, integratie-, keten-, contract-, regressie-, rook- en acceptatietests.
- Geavanceerde methoden: eigenschapsgebaseerde tests, mutatietests, fuzztests,
  differentiële tests, metamorfische tests en modelgebaseerde tests.
- Niet-functionele tests: prestatie-, belasting-, stress-, duur-, betrouwbaarheids-,
  herstel-, compatibiliteits- en beveiligingstests.
- Datakwaliteit: schemavalidatie, integriteit, volledigheid, vergelijking van
  bron en resultaat, idempotentie en reproduceerbaarheid.
- Formele verificatie: modelcontrole, stellingbewijzen, symbolische uitvoering
  en abstracte interpretatie.
- Overige controles: handmatige en verkennende tests, codebeoordeling en collegiale toetsing.

## Risico's en impact
Wie of wat kan geraakt worden? Wanneer en hoe migreer je of draai je terug?

## Bewijs van voltooiing
Welk rapport, artefact of reproduceerbaar commando heeft de beoordelaar nodig?

## Openstaande vragen
Welk besluit ontbreekt nog? Benoem wie beslist en of het antwoord de start blokkeert.

## Referenties
Verwijs alleen naar relevante documentatie, besluiten, bronmateriaal of verwante tickets.
-->
