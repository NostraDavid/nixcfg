# Laat lezers een gereserveerd boek vrijgeven voor de volgende lezer

## Context

In de bibliotheekapp kan nu alleen de balie een reservering annuleren. Zolang de
balie gesloten is, blijft het enige exemplaar onnodig bezet.

## Doel

Een lezer kan een eigen reservering annuleren. Een andere lezer kan het
vrijgekomen exemplaar vervolgens zonder tussenkomst van de balie reserveren.

## Afbakening

Het eerste deelticket maakt annuleren mogelijk in **Mijn reserveringen** en
geeft het exemplaar vrij. Het tweede laat een al geopend catalogusscherm de
beschikbaarheid automatisch bijwerken. De catalogus kan een beschikbaar boek al
reserveren. Wachtlijsten en berichten per e-mail vallen buiten dit doel.

## Invarianten

Per exemplaar bestaat op elk moment hoogstens één actieve reservering.

## Acceptatiecriteria

- [ ] Een lezer kan uitsluitend eigen reserveringen annuleren.
- [ ] Na annulering verschijnt het exemplaar binnen tien seconden als
      beschikbaar in een andere geopende sessie, zonder handmatig verversen.
- [ ] Na de volgende reservering ziet alleen de nieuwe eigenaar het exemplaar
      bij de actieve reserveringen.

## Testen en verificatie

- [ ] Reserveer in de lokale demo het enige exemplaar B1 als lezer A. Probeer
      als B de reservering van A te annuleren. De app weigert dit en B1 blijft
      bij A staan.
- [ ] Open de catalogus als B, annuleer als A en meet tot B kan reserveren. Dit
      duurt hoogstens tien seconden. Reserveer als B en controleer beide
      lijsten: B1 staat eenmaal bij B en niet bij A.
- [ ] Annuleer als B. Laat A en B tegelijk B1 reserveren. Precies één aanvraag
      slaagt en er is één actieve reservering.
