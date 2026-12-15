# Breng de berekening van verzendkosten op één plek onder

## Context

In de webwinkel berekenen `winkelmand.py` en `factuur.py` elk de verzendkosten
voor binnenlandse bestellingen. Bij een tariefwijziging moeten ontwikkelaars
dezelfde grens en bedragen op twee plaatsen aanpassen.

## Doel

Laat beide modules de verzendkosten in eurocenten opvragen bij één functie in
`tarieven.py`. Behoud het bestaande gedrag van de winkelmand en de factuur.

## Invarianten

Het subtotaal na korting bepaalt het tarief. Onder 5000 cent kost verzending 495
cent. Vanaf 5000 cent is verzending gratis.

## Acceptatiecriteria

- [ ] Alleen `tarieven.py` bevat de tariefgrens en het verzendbedrag.
- [ ] Beide modules leveren voor dezelfde bestelling dezelfde verzendkosten als
      vóór de wijziging.
- [ ] De bestaande publieke functies behouden hun namen, parameters en
      retourtypen.

## Testen en verificatie

- [ ] Voer lokaal vóór en na de wijziging
      `pytest tests/test_winkelmand.py tests/test_factuur.py` uit. Beide runs
      eindigen zonder fouten.
- [ ] Geef beide modules in de regressietests bestellingen van 4999, 5000 en
      5001 cent zonder korting. De verzendkosten zijn respectievelijk 495, 0 en
      0 cent.
- [ ] Pas in beide tests op 5001 cent een korting van 2 cent toe. Beide
      uitkomsten stijgen naar 495 cent verzendkosten.
