# Verkort de mediane verwerking van een miljoen meetwaarden tot 60 seconden

## Context

De nachtelijke import mist het beschikbare tijdslot. De nulmeting met versie
2.3.0 duurt mediaan 84 seconden op de gereserveerde testmachine
`import-bench-01` met vier vaste Ryzen 7 7700-kernen, 8 GiB geheugen en een
lokale SSD. Gebruik voor beide versies dezelfde systeemkopie
`import-bench-2026-06`.

## Doel

Laat de import van `metingen.csv` binnen het tijdslot passen zonder de uitvoer
te veranderen.

## Acceptatiecriteria

- [ ] Over tien gemeten uitvoeringen bedraagt de mediaan maximaal 60 seconden en
      is geen enkele uitvoering langer dan 75 seconden.
- [ ] De uitvoer bevat dezelfde miljoen meetwaarden in dezelfde volgorde en
      notatie als versie 2.3.0.

## Testen en verificatie

- [ ] Maak een UTF-8-bestand met LF-regelafbrekingen, kop `id,waarde` en voor
      elk geheel getal `i` van 1 tot en met 1000000 een regel met `i` en
      `i % 100`, gescheiden door een komma.
- [ ] Meet op de beschreven machine voor beide versies
      `meet import metingen.csv resultaat.csv` van processtart tot afsluiten.
      Draai per versie eerst één opwarmronde en daarna tien rondes zonder andere
      taken. Verwijder vóór elke ronde het uitvoerbestand. Het gemiddelde van
      tijd vijf en zes in de gesorteerde nieuwe reeks is hoogstens 60 seconden;
      het maximum is 75 seconden of minder.
- [ ] Bereken na elke ronde de SHA-256 van het resultaat. Alle hashes komen
      overeen met die van de nulmeting.

## Bewijs van voltooiing

Lever de twintig meetwaarden, beide versienummers, de medianen en de hash aan.
