# Toon de laatste geslaagde import in het beheeroverzicht

## Doel

Een beheerder moet op `/beheer/import` kunnen zien hoe actueel de gegevens zijn,
ook als de meest recente poging is mislukt.

## Acceptatiecriteria

- [ ] Het veld **Laatste geslaagde import** toont het eindtijdstip van de
      laatste geslaagde import in UTC, tot op de minuut.
- [ ] Een mislukte of lopende import verandert dit tijdstip niet.
- [ ] Zonder eerdere succesvolle import staat er **Nog geen geslaagde import**.

## Testen en verificatie

- [ ] Open het overzicht met een lege importhistorie. De tekst voor een lege
      historie verschijnt in plaats van een datum.
- [ ] Registreer een succesvolle import op 3 mei 2026 om 19.04 UTC, een fout om
      20.00 UTC en een lopende poging vanaf 21.00 UTC. Na verversen staat er
      `03-05-2026 19:04 UTC`. Laat de laatste poging om 21.15 UTC slagen. Na
      verversen staat er `03-05-2026 21:15 UTC`.
