# Behoud de laatste dag van het gekozen datumbereik

## Context

In versie 2.4.1 van het urenportaal op Ubuntu 24.04 met Firefox 140 en tijdzone
UTC:

1. Registreer voor project P7 op 30 juni 2026 om 14.00 uur twee uur werk.
2. Open **Rapporten** en kies P7 met 1 tot en met 30 juni 2026.
3. Kies **Download CSV**.

Het scherm toont de boeking, maar het bestand bevat alleen de kolomkoppen. De
boeking hoort ook in de export.

## Doel

Laat de CSV-export dezelfde kalenderdagen gebruiken als het rapport op het
scherm.

## Acceptatiecriteria

- [ ] De export bevat alle boekingen op de begin- en einddatum, ook bij een
      periode van één dag.
- [ ] Boekingen vanaf middernacht op de volgende dag ontbreken in het bestand.

## Testen en verificatie

- [ ] Herhaal de stappen in een lege lokale testdatabase. Open de CSV als tekst:
      onder de kop staat één regel voor P7 met twee uur.
- [ ] Voeg boekingen toe op 30 juni om 23.59 uur en 1 juli om 00.00 uur.
      Exporteer alleen 30 juni: de starttijden zijn 14.00 en 23.59 uur.
