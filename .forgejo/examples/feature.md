# Filter de uitleenlijst op achterstallige boeken

## Context

Bij het openen van de bibliotheek zoekt de baliemedewerker uit welke boeken
terug hadden moeten zijn. De uitleenlijst toont ook ingeleverde boeken en boeken
die vandaag nog terug mogen komen. Daardoor moet de medewerker elke regel
afzonderlijk beoordelen.

## Doel

Met het filter **Te laat** krijgt de medewerker direct een lijst voor de
dagelijkse herinneringen.

## Acceptatiecriteria

- [ ] Het filter toont alleen openstaande uitleningen met een inleverdatum vóór
      vandaag in de tijdzone `Europe/Amsterdam`.
- [ ] De teller boven de lijst vermeldt het aantal zichtbare uitleningen.
- [ ] Uitschakelen van het filter herstelt de volledige lijst in de gekozen
      sorteervolgorde.

## Testen en verificatie

- [ ] Zet in de lokale demo de klok op 12 mei 2026 om 00.30 uur in
      `Europe/Amsterdam`. In UTC is het dan nog 11 mei. Maak drie openstaande
      uitleningen A, B en C met inleverdatums van respectievelijk 11, 12 en 13
      mei. Schakel **Te laat** in op `/uitleningen`: alleen A verschijnt en de
      teller staat op 1.
- [ ] Sorteer aflopend op inleverdatum en registreer de teruggave van A. De
      teller daalt naar 0. Schakel het filter uit: de lijst toont C, B en A.
