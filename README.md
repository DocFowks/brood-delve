# Brood Delve

Mod Factorio 2.1 (jeu de base) : couche RPG + tanières vivantes menant à des donjons procéduraux, avec boss, élites et reliques.

**Installer** : télécharger [`brood-delve-installer.zip`](../../releases/latest/download/brood-delve-installer.zip) (dernière release), tout extraire, quitter Factorio, lancer `install-brood-delve.bat` (Factorio Steam, Windows). Autres versions : copier `brood-delve_<version>.zip` de la [release](../../releases/latest) dans le dossier `mods`.

| Dossier | Rôle |
|---|---|
| `mod/brood-delve/` | le mod (racine du zip) |
| `tests/` | tests Lua purs (hors zip) |
| `tools/` | outillage Python : build, tests, chargement en jeu, assets |
| `installer/` | `install-brood-delve.bat` (Steam) |
| `site/` | site vitrine (GitHub Pages) |
| `.dev/` | local, non versionné : venv, config Factorio isolée, saves, logs |

## Build
```powershell
python tools/package_mod.py          # dist/brood-delve_<version>.zip (+ vérifications)
```
```powershell
python tools/build_installer.py      # dist/brood-delve-installer.zip (zip du mod + .bat)
```
```powershell
python tools/build_site.py --repo OWNER/NAME   # _site/ (aperçu local du site)
```
Ces trois scripts n'utilisent que la bibliothèque standard Python.

## Publier une version
1. Monter `version` dans `mod/brood-delve/info.json` et ajouter le bloc en tête de `changelog.txt`.
2. Commit, puis tag `v<version>` et push du tag : l'Action **Release** construit le zip du mod et l'installeur et les attache à la GitHub Release ; l'Action **Site** redéploie la page avec le nouveau numéro. Le bouton de téléchargement pointe toujours sur `releases/latest`.
3. Variable de dépôt optionnelle `PACKAGE_EXCLUDES` : globs (séparés par des espaces) passés à `package_mod.py --exclude`.

## Développement (tests et jeu)
```powershell
python -m venv .dev/venv
.dev/venv/Scripts/python -m pip install lupa pillow numpy
```
Créer `.dev/local.env` avec `FACTORIO_PATH=<dossier d'installation de Factorio>` (ou définir la variable d'environnement).
```powershell
.dev/venv/Scripts/python -I tools/run_tests.py            # tests purs, Lua 5.2 réel
```
```powershell
.dev/venv/Scripts/python -I tools/factorio_check.py       # crée une partie + benchmark, analyse le log
```
```powershell
.dev/venv/Scripts/python -I tools/factorio_rcon.py all    # serveur sans affichage : déterminisme, save existante, perf
```
`factorio_check.py` n'utilise jamais le profil Factorio de l'utilisateur : config, mods et log sont dans `.dev/`.
