---
name: Gegevensverwerking
about: Leg de afspraken over bron, kwaliteit, herverwerking en herstel vast.
---

<!--
Noem de gegevensstroom en het resultaat in de titel, bijvoorbeeld: Hervat de dagimport zonder dubbele candles.
Alleen Doel en Acceptatiecriteria zijn verplicht. Neem relevante extra koppen over.

## Context
Welke bron, afnemer, schemaversie en tijdzone zijn betrokken? Wat stelt één record voor?
-->

## Doel

<!-- Beschrijf welke gegevens de afnemer na verwerking moet ontvangen en wanneer. -->

<!--
## Afbakening
Welke perioden, bronnen en historische herverwerkingen vallen binnen of buiten dit ticket?

## Randvoorwaarden
Welke bronversie, contracten en veilige testgegevens moeten beschikbaar zijn?

## Invarianten
Benoem de unieke sleutel, het behoud van brongegevens en de grens van elk checkpoint.
-->

## Acceptatiecriteria

<!--
Benoem de eisen voor volledigheid, ongeldige records, herhaling en herstel.
- [ ] Na herverwerking van dezelfde batch bestaat voor elke sleutel precies één identiek resultaat.
- [ ] Het checkpoint ligt nooit voorbij het laatst duurzaam opgeslagen record.
-->

<!--
## Technische overwegingen
Welke schema- en compatibiliteitsafspraken zijn bindend? Welke opslagkeuzes staan vrij?

## Testen en verificatie
- [ ] Verwerk dezelfde batch tweemaal en vergelijk de sleutels en waarden met die na één verwerking. Er zijn geen verschillen.
- [ ] Onderbreek de import halverwege en hervat hem. Vergelijk de inhoud en het checkpoint met die van een ononderbroken import.

## Risico's en impact
Welke afnemers merken een vertraging of correctie? Hoe herstel je een afwijking?

## Bewijs van voltooiing
Welke aantallen en verschillen tonen de aansluiting tussen bron, afgewezen records en resultaat?

## Referenties
Verwijs naar het geldende gegevenscontract of de schemaversie.
-->
