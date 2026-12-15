# Herstel het ontbrekende dagrapport van 14 juni zonder dubbele verzending

## Context

Op 15 juni 2026 om 02.00 UTC stopte de nachtelijke rapporttaak na het berekenen
van 48 orderregels voor 14 juni. Het archief bevat geen rapport. De
verzendregistratie bevat wel één geslaagde verzending aan de boekhouding. De
oorzaak van het stoppen is nog onbekend.

## Doel

Herstel het ontbrekende archiefbestand en toon aan dat de volgende twee geplande
uitvoeringen zonder handmatige ingreep verlopen.

## Afbakening

Herstel alleen het archief. Onderzoek naar de oorzaak en structurele preventie
horen in een vervolgticket. Verzend het rapport niet opnieuw.

## Randvoorwaarden

Zonder toestemming van de dienstbeheerder is herstel in de gedeelde omgeving
geblokkeerd. De lokale herstelproef kan wel beginnen.

## Acceptatiecriteria

- [ ] Het archief bevat voor 14 juni precies één rapport met de 48 unieke
      ordernummers uit de afgesloten dagstaat en een totaal van 125040 cent.
- [ ] Het aantal geslaagde verzendingen voor 14 juni blijft één.
- [ ] De geplande taken van 16 en 17 juni leveren zonder handmatige ingreep elk
      vóór 02.15 UTC het volledige rapport van de voorgaande dag op.

## Testen en verificatie

- [ ] Gebruik in **Rapportbeheer → Dagstaten** voor 14 juni de optie **Alleen
      archief herstellen**. Doe dit tweemaal in een geïsoleerde kopie met een
      lege archiefmap en een gesimuleerde verzenddienst. Vergelijk de 48 nummers
      en de som met de dagstaat. Er is één bestand en de dienst ontving geen
      verzoek.
- [ ] Vergelijk na goedgekeurd herstel in **Dagstaten** de ordernummers en
      totalen van het archief met de afgesloten dagstaat. In **Verzendingen**
      staat voor 14 juni nog één geslaagde verzending.
- [ ] Herhaal de vergelijking voor 15 en 16 juni. In **Taakhistorie** staat bij
      beide uitvoeringen als bron **Planning**, als eindtijd een tijd vóór 02.15
      UTC en geen handmatige herstart.

## Risico's en impact

Stop bij afwijkende totalen. Houd het bestand dan buiten het archief en meld het
verschil aan de dienstbeheerder.
