# Werk de testomgeving bij van pytest 8.3.4 naar 8.3.5

## Context

Het project gebruikt Python 3.12 en uv. De ontwikkelgroep in `pyproject.toml`
legt pytest vast op 8.3.4. De onderhoudsafspraak is om binnen de reeks 8.3 de
laatste correctieversie te gebruiken.

## Doel

Laat ontwikkelaars en CI met hetzelfde vergrendelde pytest 8.3.5 testen.

## Afbakening

De Python-versie, de productieafhankelijkheden en de geselecteerde tests blijven
gelijk.

## Acceptatiecriteria

- [ ] Een schone installatie uit `uv.lock` levert pytest 8.3.5 op.
- [ ] De 126 bestaande tests slagen op Python 3.12 zonder nieuwe uitsluitingen.
- [ ] De versies van alle andere pakketten in het vergrendelbestand blijven
      gelijk.

## Testen en verificatie

- [ ] Voer in een schone projectkopie `uv sync --locked --python 3.12` uit.
      `uv run --locked pytest --version` meldt `pytest 8.3.5`.
- [ ] Voer `uv run --locked pytest -q` uit. Het overzicht meldt 126 geslaagde
      tests en geen overgeslagen tests.
- [ ] Vergelijk de pakketnamen en versies in beide versies van `uv.lock`. Alleen
      bij pytest verschilt het versienummer.
