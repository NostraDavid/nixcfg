# Maak handmatig bijwerken van de lijst met rapportkolommen overbodig

## Context

Het orderrapport bewaart de zichtbare kolommen in `rapport/kolommen.json`. De
CSV-export heeft daarnaast een eigen lijst in `rapport/export.py`. Bij de
laatste twee kolomwijzigingen week de download af van de schermweergave.

## Doel

Laat een beheerder de zichtbare velden en hun volgorde voor scherm en export in
één configuratie wijzigen, zonder code aan te passen.

## Afbakening

De veldnaam blijft de kolomkop. Hernoemen valt buiten dit ticket. Dit betreft
alleen het orderrapport. De factuurexport heeft een wettelijk vastgestelde
volgorde en blijft ongewijzigd.

## Acceptatiecriteria

- [ ] Elke geconfigureerde kolom verschijnt eenmaal en in dezelfde volgorde op
      het scherm en in de CSV, met de bijbehorende waarde.
- [ ] Met de bestaande configuratie blijft de CSV byte voor byte gelijk.

## Testen en verificatie

- [ ] Exporteer lokaal order 7 met klantnaam `Sam` voor en na de wijziging met
      dezelfde configuratie. `cmp oud.csv nieuw.csv` eindigt met code 0.
- [ ] Wijzig alleen de configuratie van `["ordernummer","klant"]` naar
      `["klant","ordernummer"]`. Herstart de demo. De tabel en de CSV tonen
      `klant` vóór `ordernummer` met als eerste rij `Sam` en `7`.
- [ ] Stel `["klant"]` in en herstart de demo. Beide weergaven bevatten precies
      één kolom met de kop `klant` en de waarde `Sam`.
