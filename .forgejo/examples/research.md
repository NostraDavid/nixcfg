# Meet het effect van een index op de archiefzoekopdracht

## Context

Het lokale berichtenarchief zoekt vaak alle berichten van één kanaal op. De
SQLite-tabel `berichten(id INTEGER PRIMARY KEY, kanaal INTEGER, tekst TEXT)`
heeft nog geen index op `kanaal`. Een extra index neemt schijfruimte in.

## Doel

Toets de hypothese dat een index op `kanaal` de mediane zoektijd minstens
halveert en de database hoogstens 10% groter maakt. Leg de afweging vast in
`onderzoek/archief.md`.

## Acceptatiecriteria

- [ ] Het rapport bevat het meetscript, de SQLite-versie, de machinegegevens en
      de afzonderlijke meetwaarden voor beide varianten.
- [ ] De conclusie vermeldt per grens of de metingen de hypothese ondersteunen
      en onderbouwt een advies over invoering.

## Testen en verificatie

- [ ] Maak lokaal twee identieke databases met id’s 1 tot en met 100000, kanaal
      `id % 100` en tekst `bericht`. Indexeer alleen de tweede.
      `SELECT * FROM berichten WHERE kanaal = 7` levert in beide dezelfde 1000
      id’s op.
- [ ] Lees na één opwarmronde per variant dertig keer alle resultaten uit.
      Bereken uit de ruwe tijden beide medianen en vergelijk de bestandsgroottes
      in bytes na sluiten. De verhoudingen komen afgerond op twee decimalen
      overeen met het rapport.
