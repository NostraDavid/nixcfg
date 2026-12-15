# Tickets schrijven voor Forgejo

Kies het kleinste sjabloon dat past bij het resultaat. Een ontwikkelaar of
AI-agent moet het werk zonder het voorafgaande gesprek kunnen uitvoeren. Een
ander moet aan de hand van het ticket kunnen vaststellen of het resultaat klopt.

## Van idee naar ticket

1. Kies in Forgejo **Nieuw issue** en geef het ticket een titel die ook in de
   lijst duidelijk is. Noem de handeling of afwijking en het betrokken
   onderdeel. Prioriteit hoort in de zijbalk, niet in de titel. Gebruik dus geen
   voorvoegsel als `[P1]`, ook niet als er nog geen prioriteitslabel is. De
   eerste kop van elk [voorbeeld](examples/) is de titel, niet de eerste regel
   van de beschrijving.
2. Vul in de beschrijving **Doel** en **Acceptatiecriteria** in. Alleen deze
   twee onderdelen zijn verplicht. In de bron staan tussen `<!--` en `-->`
   schrijfhulp, voorbeelden en optionele koppen. Neem alleen de relevante koppen
   over, buiten het commentaar. Verwijder de hulptekst vóór publicatie.
   Commentaar is niet zichtbaar in de weergave, maar wel in de bron.
3. Beschrijf per criterium **wat waar moet zijn**. Voeg **Testen en
   verificatie** toe als de manier van toetsen ertoe doet. Noteer dan per
   controle de methode, invoer, omgeving en verwachte uitkomst. Gebruik de
   [keuzelijst in de bron van het algemene sjabloon](ISSUE_TEMPLATE/ticket.md)
   als geheugensteun, niet als verplichte testlijst.
4. Gebruik de [zijbalk](#zijbalk) voor planning en toewijzing. Leg echte
   blokkades tussen tickets vast als afhankelijkheden in Forgejo. Verwijs naar
   een verwant ticket dat de start niet verhindert onder **Referenties**.
   Beschrijf alleen externe afhankelijkheden in de tekst en geef aan of ze
   blokkeren.
5. Controleer het voorbeeld van de weergave. Verwijder lege koppen, dubbele
   informatie, gevoelige gegevens en verwijzingen als “zoals besproken”. Gebruik
   synthetische invoer. Neem geen voorbeeldwaarden als eis over.

| Onderdeel           | Voorbeeld bij een import                                                                                                                         |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| Acceptatiecriterium | Een tweede verwerking van dezelfde batch verandert geen enkele opgeslagen waarde.                                                                |
| Verificatie         | Verwerk batch A tweemaal in een lege testdatabase. Vergelijk na elke verwerking de gesorteerde sleutels en waarden. De verschillenlijst is leeg. |
| Bewijs              | Lever het testcommando, de gebruikte batch en de verschillenlijst op.                                                                            |

## Welk sjabloon past?

De voorbeelden zijn fictieve, ingevulde tickets. De laatste kolom laat zien
waarmee een onafhankelijke beoordelaar het resultaat kan toetsen.

| Sjabloon                                              | Kies dit voor                                             | Voorbeeld en controle                                                                                       |
| ----------------------------------------------------- | --------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| [Algemene taak](ISSUE_TEMPLATE/ticket.md)             | Eén afgebakende taak zonder bijzonder type.               | [Laatste import](examples/ticket.md): vergelijk de getoonde tijd met de laatste geslaagde poging.           |
| [Nieuwe functionaliteit](ISSUE_TEMPLATE/feature.md)   | Een nieuwe mogelijkheid voor een gebruiker.               | [Uitleenfilter](examples/feature.md): controleer de datumgrens en de teller.                                |
| [Fout](ISSUE_TEMPLATE/bug.md)                         | Een afwijking van bestaand gedrag.                        | [CSV-export](examples/bug.md): reproduceer de fout rond middernacht.                                        |
| [Refactoring](ISSUE_TEMPLATE/refactor.md)             | Een bekende structuurwijziging met gelijkblijvend gedrag. | [Verzendkosten](examples/refactor.md): vergelijk beide berekeningen rond de tariefgrens.                    |
| [Onderzoek](ISSUE_TEMPLATE/research.md)               | Ontbrekende kennis of een te toetsen hypothese.           | [Archiefindex](examples/research.md): bereken snelheidswinst en ruimtegebruik opnieuw.                      |
| [Infrastructuur](ISSUE_TEMPLATE/infrastructure.md)    | Een wijziging van de beheerde systeemtoestand.            | [Geheugenlimiet](examples/infrastructure.md): lees de effectieve waarden na herstart en terugval uit.       |
| [Gegevensverwerking](ISSUE_TEMPLATE/data-pipeline.md) | Een gegevensstroom met kwaliteits- of herstelgaranties.   | [Minuutcandles](examples/data-pipeline.md): controleer rijen en checkpoint na een onderbreking.             |
| [Migratie](ISSUE_TEMPLATE/migration.md)               | Een overgang met tussenstappen en een terugweg.           | [Magazijncodes](examples/migration.md): vergelijk schema en waarden na heen- en terugmigratie.              |
| [Documentatie](ISSUE_TEMPLATE/documentation.md)       | Een taak die de lezer zelfstandig moet kunnen uitvoeren.  | [Lokale voorvertoning](examples/documentation.md): volg de instructies in een schone kopie.                 |
| [Overkoepelend doel](ISSUE_TEMPLATE/epic.md)          | Een gezamenlijk resultaat met meerdere deeltickets.       | [Reserveringen](examples/epic.md): volg één exemplaar door twee gebruikerssessies.                          |
| [Onderhoud](ISSUE_TEMPLATE/maintenance.md)            | Een terugkerende taak of afgebakende update.              | [pytest-update](examples/maintenance.md): controleer versie, pakketverschillen en testresultaten.           |
| [Prestatieverbetering](ISSUE_TEMPLATE/performance.md) | Een meetbaar doel ten opzichte van een nulmeting.         | [Dagimport](examples/performance.md): bereken de mediaan en vergelijk uitvoerbestanden.                     |
| [Technische schuld](ISSUE_TEMPLATE/technical-debt.md) | Een aantoonbare onderhoudslast die moet afnemen.          | [Rapportkolommen](examples/technical-debt.md): wijzig de volgorde op één plek.                              |
| [Ontwerpbesluit](ISSUE_TEMPLATE/decision.md)          | Een onderbouwde keuze uit alternatieven.                  | [Importvoortgang](examples/decision.md): toets de aanbeveling aan twee storingsmomenten.                    |
| [Incident](ISSUE_TEMPLATE/incident.md)                | Herstel van een concreet opgetreden verstoring.           | [Dagrapport](examples/incident.md): vergelijk de dagstaat en sluit dubbele verzending uit.                  |
| [Verificatie](ISSUE_TEMPLATE/verification.md)         | Het bewijs zelf als resultaat.                            | [Dubbele uitlening](examples/verification.md): vergelijk de bereikbare toestanden met een foutieve variant. |

## Zijbalk

Bij nieuwe en bestaande tickets toont `forgejo-tickets` de huidige en
voorgestelde waarden apart van de beschrijving. Je kunt ook alleen de zijbalk
laten beoordelen. Goedkeuring van de tekst wijzigt geen koppelingen.

| Veld             | Wanneer invullen?                                                                        |
| ---------------- | ---------------------------------------------------------------------------------------- |
| Branch of tag    | Alleen als het werk specifiek voor die branch of versie geldt.                           |
| Labels           | Gebruik bestaande labels voor type, onderdeel en vastgestelde prioriteit.                |
| Mijlpaal         | Het ticket hoort bij een concrete, open oplevering.                                      |
| Project          | Het ticket hoort op een bekend bord, eventueel in een specifieke kolom.                  |
| Toewijzing       | De verantwoordelijke is bekend en kan het ticket toegewezen krijgen.                     |
| Einddatum        | Er is een afgesproken opleverdatum. Een vervaldatum is niet automatisch de opleverdatum. |
| Afhankelijkheden | Een ander ticket moet eerst klaar zijn. Controleer ook de richting.                      |

Bij Thaumatorium markeert `origin/ai` tickets waarvan AI de inhoud heeft
opgesteld, ook na menselijke controle. Zonder dit label gaan we uit van een
menselijke auteur. Alleen redactie, opmaak of plaatsing door AI telt niet mee.

Een leeg veld kan terecht leeg zijn. De skill noemt ontbrekende informatie en
stelt zo nodig nieuwe labels voor, maar maakt die niet zonder aparte toestemming
aan. Niet te controleren velden blijven herkenbaar als onbekend. Als `fj` een
veld niet ondersteunt, gebruikt de skill een beschikbare geautoriseerde API of
webinterface, of vermeldt de handmatige stap bij de oplevering.

## Definition of Ready

Een ticket is uitvoerbaar zodra alle toepasselijke punten kloppen. Een onderzoek
mag een open vraag hebben als het beantwoorden ervan het doel is.

- De uitvoerder kent de beginsituatie, het gewenste resultaat en de grenzen van
  de taak. Het ticket bevat voldoende informatie om de relevante code, gegevens
  of omgeving te vinden.
- Elk acceptatiecriterium beschrijft een waarneembare uitkomst. Een tweede
  persoon kan de uitkomst beoordelen zonder mondelinge toelichting.
- Randvoorwaarden zoals toegang, veilige testgegevens en noodzakelijke besluiten
  zijn geregeld. Blokkerende vragen zijn beantwoord en blokkades voor de start
  zijn opgelost.
- Waar van toepassing is duidelijk wat onveranderd moet blijven, wat bindend is,
  wat slechts een voorkeur is en wat de uitvoerder zelf mag kiezen. Een ticket
  verleent geen toestemming voor een uitrol of een onomkeerbare actie.

## Definition of Done

Deze afspraken gelden voor het project. Kopieer ze niet naar elk ticket.

- De acceptatiecriteria zijn aantoonbaar gehaald en de invarianten zijn
  behouden. De beoordelaar kan de relevante controles herhalen.
- De toepasselijke tests zijn toegevoegd of bijgewerkt en de afgesproken
  geautomatiseerde controles slagen. Code, documentatie en configuratie volgen
  de projectafspraken en beschrijven dezelfde toestand.
- Wijzigingen zijn reproduceerbaar. Waar nodig zijn migratie, terugval,
  foutregistratie en bewaking getest. Een nog ontbrekende controle staat
  expliciet bij de oplevering en geldt niet als geslaagd.
- De vereiste beoordeling is afgerond. Het bewijs is vindbaar bij de oplevering.
  Werk buiten de afbakening staat waar nodig in aparte tickets.

## Gebruik met Forgejo en de skill

**Via de skill** zijn alle sjablonen en voorbeelden in elke persoonlijke
Forgejo-repository bruikbaar. `assets/library` in `forgejo-tickets` verwijst
rechtstreeks naar deze map in nixcfg. De skill leest daar het sjabloon en het
bijbehorende voorbeeld, maar bepaalt de bestemming aan de hand van het
doelproject. Je hoeft er geen bestanden aan toe te voegen.

**Via de webinterface** geldt de keuzelijst per repository.
[Forgejo leest sjablonen van de standaardbranch](https://forgejo.org/docs/latest/user/repository/issue-pull-request-templates/).
Alleen de bestanden in `ISSUE_TEMPLATE/` verschijnen hier in de keuzelijst. De
YAML-kop van elk Markdown-bestand bevat `name` en `about`. Er zijn geen
automatische labels, titelvoorvoegsels of vaste branches. De instelling voor
lege issues blijft ongewijzigd.

Een YAML-formulier kan velden afdwingen, keuzelijsten tonen en invoer valideren.
Hier gebruiken we Markdown: bij een kleine taak volstaan twee koppen en `fj` 0.7
accepteert via `--body-file` dezelfde ingevulde tekst als de webeditor. Voor
YAML verwacht die versie een afzonderlijk formulierformaat. Forgejo dwingt de
twee koppen bij Markdown dus niet af. Controleer ze bij het schrijven en
beoordelen.

Vraag `forgejo-tickets` bijvoorbeeld: “Maak alleen een concept voor het
hervatten van een onderbroken import.” De skill kiest een sjabloon, maakt
blokkerende vragen zichtbaar en toont vóór publicatie de bestemming en de
volledige inhoud. De sleutel voor `fj` is de bestandsnaam zonder `.md`.
`fj issue templates -r "$repo"` toont wat het doelproject daadwerkelijk
aanbiedt. Zonder passend projectsjabloon gebruikt de skill `--no-template` met
de volledig ingevulde tekst uit de bibliotheek, mits het project vrije issues
toestaat. Bij een verplicht projectsjabloon past de skill de inhoud aan dat
formulier aan of vraagt om een keuze als niets past.

## Sjablonen en integratie testen

Voeg bij een nieuw type een sjabloon en een gelijknamig voorbeeld toe en werk de
tabel bij. Maak nieuwe bestanden vóór de controles zichtbaar voor de Git-flake
met `git add -N -- <bestand>`.

- `just check-agent-instructions` controleert de structuur, de voorbeelden en de
  koppelingen naar de skill.
- `just check-forgejo-tickets` voert op x86_64-Linux dezelfde integratieproef
  uit als CI. De proef start achtereenvolgens de vastgelegde LTS- en reguliere
  Forgejo-versie in de Nix-sandbox, met tijdelijke accounts en een eigen
  SQLite-database. Je hebt geen Forgejo-account of `fj`-aanmelding nodig.

De proef controleert de gerenderde koppen, verborgen schrijfhulp en
selectievakjes. Daarna maakt `fj` elk voorbeeld aan in een repository met en een
zonder eigen sjablonen. De proef leest de opgeslagen tekst terug en controleert
dat de branches en commits niet veranderen. Een afzonderlijke test controleert
labels, mijlpaal, toewijzingen, afhankelijkheden, branch, tag en einddatum, ook
nadat de titel en beschrijving zijn gewijzigd. Projectborden vallen buiten deze
API-proef.
