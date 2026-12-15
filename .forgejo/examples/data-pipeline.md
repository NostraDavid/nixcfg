# Hervat de import van OHLC-candles zonder ontbrekende minuten

## Context

De importeur leest per symbool afgesloten minuutcandles in chronologische
volgorde. Na een storing kan de bron de laatste batch opnieuw aanbieden. Het
checkpoint geeft per symbool de laatst opgeslagen minuut aan.

## Doel

Voorkom dubbele of ontbrekende minuten na een storing.

## Invarianten

De tabel `candles` heeft als primaire sleutel
`(symbool TEXT, start TIMESTAMPTZ)`. De starttijd ligt op een hele UTC-minuut.
De verplichte kolommen `open`, `high`, `low` en `close` hebben type
`NUMERIC(12,4)`. Het checkpoint ligt nooit voorbij de laatst opgeslagen candle.
De bronbestanden blijven ongewijzigd.

## Acceptatiecriteria

- [ ] Herhaalde verwerking van dezelfde batch verandert geen rijen of koersen.
- [ ] De candles en het checkpoint van een batch worden samen vastgelegd of
      samen teruggedraaid.
- [ ] Hervatten levert dezelfde sleutels, koersen en eindtijd op als een
      ononderbroken import.

## Technische overwegingen

De transactiegrens ligt vast. Hergebruik bij voorkeur de bestaande lezer. De
uitvoerder kiest zelf hoe de importeur herhaalde records herkent.

## Testen en verificatie

- [ ] Importeer in een lege lokale PostgreSQL-testdatabase tweemaal voor `TST`
      de minuten 10.00 en 10.01 UTC op 1 maart 2026 met telkens OHLC
      `(10,12,9,11)`. De tabel bevat twee rijen met die koersen en het
      checkpoint staat op 10.01.
- [ ] Bied de minuten 10.02 en 10.03 met dezelfde koersen aan. Verbreek de
      schrijversverbinding na de eerste rij. Herhaal de proef vanaf 10.01 met
      een onderbreking na beide rijen maar vóór de checkpointupdate. Open na
      elke afgebroken transactie een nieuwe verbinding. Alleen de eerste twee
      rijen en checkpoint 10.01 mogen zichtbaar zijn.
- [ ] Hervat de import en vergelijk met een ononderbroken import in een lege
      database. Beide bevatten vier identieke rijen en checkpoint 10.03. De
      hashes van de bronbestanden zijn gelijk aan die van vóór de proef.
