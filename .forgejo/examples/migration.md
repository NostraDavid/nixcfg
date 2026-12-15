# Vervang magazijncodes in de voorraad door verwijzingen

## Context

De tabel `voorraad` bevat per artikel één rij met `artikel_id`, `magazijncode`
en `aantal`. De database accepteert ook codes die ontbreken in de unieke kolom
`magazijnen.code`.

## Doel

Vervang `voorraad.magazijncode` door de verplichte verwijzing `magazijn_id` naar
`magazijnen.id`. Maak de omzetting omkeerbaar zolang de magazijncodes gelijk
blijven.

## Acceptatiecriteria

- [ ] Elk artikel behoudt zijn magazijn en aantal.
- [ ] De kolom `magazijncode` is vervangen door `magazijn_id`, die geen
      ontbrekende waarde toestaat.
- [ ] De nieuwe vreemde sleutel verhindert verwijzingen naar ontbrekende
      magazijnen.
- [ ] Bij een onbekende code stopt de migratie zonder wijzigingen aan schema of
      gegevens.
- [ ] De terugmigratie herstelt de oorspronkelijke kolommen en waarden.

## Testen en verificatie

- [ ] Vul lokaal een tijdelijke PostgreSQL-database met magazijnen `(1,A)` en
      `(2,B)` en voorraad `(7,B,0)` en `(8,A,12)`. Voer migratie 014 vooruit
      uit. Gesorteerd op artikel zijn de rijen `(7,2,0)` en `(8,1,12)`.
- [ ] Controleer dat `magazijncode` ontbreekt. Wijzig bij artikel 7 in
      afzonderlijke transacties `magazijn_id` naar 99 en naar `NULL`. PostgreSQL
      weigert beide wijzigingen met respectievelijk `23503` en `23502`.
- [ ] Voer 014 achteruit uit en vergelijk de tabeldefinitie en gesorteerde rijen
      met de beginsituatie. Beide zijn identiek.
- [ ] Vervang code B bij artikel 7 door X. Bewaar het schema en alle rijen en
      herhaal de heenmigratie. Deze stopt met vermelding van X. Vergelijk met de
      zojuist bewaarde toestand: schema en rijen zijn identiek.
