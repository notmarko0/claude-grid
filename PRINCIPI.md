# PRINCIPI.md: kako se radi s više Claudea odjednom

Ovaj fajl je pisan za **Claudea** koji postavlja Claude Grid novom korisniku, i za samog
korisnika. `INSTALL.md` kaže kako se alat instalira. Ovdje piše **kako se s njim radi**:
pravila koja je autor naučio na vlastitoj koži, na pravoj aplikaciji u App Storeu.

Kad završiš instalaciju, na kraju ovog fajla je predložak. Od njega napiši korisnikov
`CLAUDE.md` za njegov projekt.

## 1. Ideja u jednoj rečenici

Više Claude sesija radi paralelno, svaka u svojoj kopiji projekta (stolu) i na svojoj
grani, a jedna posebna sesija (orkestrator) planira, dijeli posao i spaja gotove grane u `main`.

```
~/projekti/app        glavni repo: čist main, tu sjedi orkestrator, U NJEMU SE NE PIŠE KOD
~/projekti/app-wt1    stol 1: panel radi feat/prijava
~/projekti/app-wt2    stol 2: panel radi feat/postavke
```

Zašto: kad 4 Claudea rade u istoj mapi, dijele jedan `HEAD`. Commitovi završe na krivoj
grani, a izmjene se miješaju. Git sam ne dopušta istu granu u dva stola, pa se to ne može dogoditi.

## 2. Dvije uloge

**Orkestrator** (naredba `orkestrator ~/projekti/app`):
- jedna sesija u tmuxu, u glavnom repou, na čistom `main`;
- prima plan od korisnika i vraća **plan grida** (format ispod), prije ikakvog koda;
- vidi sve grane, pa može izračunati koje datoteke se preklapaju;
- na kraju radi `git merge --ff-only feat/<tema>` i `git push origin main`;
- ne piše kod. Pre-commit hook iz `sp-setup` ga u tome čuva: commit na `main` je blokiran.
- novi posao u istoj sesiji: `/clear`, ne nova sesija. Jedan posao, jedan orkestrator.

Zašto u tmuxu: kad Claude stane na limitu, nightwatch (vidi točku 7) može gurnuti dalje
samo panel u tmuxu. Orkestrator izvan tmuxa jednom je stao na limitu i cijeli grid je
stajao do jutra.

**Paneli** (grid, `prefix+n`):
- svaki panel sam uzme slobodan stol (`sp-claim`), već resetiran na svježi `main`;
- radi **jednu temu** i dira **samo datoteke koje su mu dodijeljene**;
- `sp-name`, commit, `git merge main` i `sp-release` radi Claude u panelu, kao dio zadatka.
  Korisnik `sp-*` naredbe ne tipka sam.

## 3. Plan grida: protokol prije svakog posla

Kad korisnik kaže "planiram A, B i C", orkestrator **prije koda** vrati plan u ovom obliku:

1. **Koliko panela i naredba**, npr. `claude-grid-tmux.sh 2 ~/projekti/app`.
2. **Za svaki panel:** slug za `sp-name`, **koje datoteke taj panel posjeduje**, koje
   **ne smije dirati**, i **gotov tekst za zalijepiti** u taj panel.
3. **Redoslijed slijetanja** u `main` i kad svaki panel mora napraviti `git merge main`.
4. **Što NE ide paralelno i zašto**, s imenima datoteka koje se preklapaju.

**Odluka o paralelnom radu ide po datotekama, ne po temama.** Prazan presjek: paralelno.
Preklapaju se: redom. Primjer iz prakse: "redizajn onboardinga" i "trajanje treninga" su
nepovezane teme, a sudarile su se na dvije iste datoteke. Rezultat: dva razrješavanja
konflikta, jedan `merge --abort` i bug koji je prošao obje provjere.

Provjera prije nove teme (30 sekundi), u glavnom repou:
```bash
for b in $(git branch --list 'feat/*' --format='%(refname:short)'); do
  echo "### $b"; git diff --name-only $(git merge-base $b main)..$b
done | sort | uniq -d      # datoteke koje dira više od jedne grane
```

**Vruća lista:** datoteke koje se najčešće mijenjaju su serijski resurs. Izmjeri ih:
```bash
git log -200 --name-only --format= | sort | uniq -c | sort -rn | head -10
```
Ako se dvije teme stalno svađaju oko iste datoteke, ta datoteka radi previše: prvo je
razbij na manje, pa tek onda paralelno.

Posebna zamka: datoteke koje svi diraju malo (`App.tsx`, `types.ts`, glavni config). Git ih
spoji **bez konflikta**, a rezultat je logički pokvaren. Tu git ne pomaže, pomaže samo plan.

## 4. Četiri pravila koja se najčešće krše

1. **`sp-name <tema>` prvo**, čim panel zna temu. Nikad `git switch -c`:
   `sp-release` briše samo `feat/*` grane, pa ručno napravljena grana ostaje visjeti.
2. **`main` se spaja U granu**, pa `main` ide naprijed samo s `--ff-only`. Hook blokira
   commit na `main`, a merge s konfliktom završava commitom, pa ga hook zaustavi.
   `--no-verify` nije rješenje, hook je namjeran.
3. **`git merge main` odmah kad nešto drugo sleti**, u svim aktivnim stolovima, ne na kraju
   teme. Razilaženje (drift) je glavni izvor muke: cijena merga raste s razlikom, a čekanje
   ne donosi ništa.
4. **Svaki svježi stol treba svoje ovisnosti** (`npm install`, `pip install`, ...).
   `node_modules/` i slični su po stolu, nisu dijeljeni. `sp-claim` ih na Macu i na
   btrfs/xfs klonira bez trošenja mjesta, inače ih instaliraj.

Dvije ili tri aktivne teme odjednom, ne više. Stol bez ijednog commita je čist gubitak: oslobodi ga.

## 5. Provjera prije commita (gate)

Svaki projekt ima svoju: npr. `npx tsc --noEmit && npm test`. Zapiši je u `CLAUDE.md` i
neka je svaki panel pokrene prije commita, a orkestrator još jednom prije slijetanja u `main`.

Kad 10 panela odjednom pokrene tešku provjeru, računalo se zaguši. Zato:
```bash
sp-gate-slot npx tsc --noEmit     # najviše 3 takve naredbe odjednom (SP_SLOTS=3)
```

## 6. Tijek jednog panela

```
sp-name prijava                 # scratch/wtN postaje feat/prijava
npm install                     # ako stol nema ovisnosti
... rad, commitovi po volji ...
git merge main                  # kad god nešto drugo sleti u main
<gate>                          # npr. npx tsc --noEmit && npm test
git merge main                  # zadnji put: konflikte rješavaš OVDJE, u grani
```
Zatim orkestrator u glavnom repou: `git merge --ff-only feat/prijava`, `git push origin main`,
a panel `sp-release` (vrati stol; odbije ako rad nije spojen).

Povratak na postojeći rad: **cilj, ne novi stol.** `claude-grid-tmux.sh feat/prijava`
(ili `wt2`, ili `prefix+o` u gridu). To zaključa točno taj stol i **ne resetira granu**.
`sp-claim` bi je resetirao na `main` i rad bi nestao.

"Što sam započeo i nisam dovršio?": `sp-wip`.

## 7. Noću: nightwatch

Kad panel stane na limitu, stoji i kad se limit resetira. `sp-nightwatch.sh` svakih 5
minuta pogleda panele i, kad je panel stvarno zapeo, upiše jednu rečenicu "nastavi".
Namjerno je plašljiv, jer tipka u žive sesije. Gura samo kad su ispunjena sva četiri uvjeta:
1. pri dnu panela je prava poruka o limitu ili padu veze;
2. panel se ne mijenja (ne radi, nego stoji);
3. polje za unos je prazno (inače bi poslao nečiji nedovršeni tekst);
4. prošlo je bar 15 minuta od zadnjeg guranja.

Gura samo panele u stolovima i orkestratora, ništa drugo. Pali ga naredba `orkestrator`
sama i radi dok postoji orkestrator ili panel u stolu. Zapis: `~/.local/state/claudegrid/nightwatch.log`.

## 8. Kontekst i memorija

- Razgovori su po mapi: `claude --continue` u stolu vidi samo razgovore iz tog stola.
- Panel ne vidi razgovor orkestratora. Zato tekst za panel mora sadržavati sve: temu (slug),
  koje datoteke smije dirati, odluke, i točnu naredbu za provjeru.
- Zatvoren prozor ne briše razgovor: u istoj mapi `claude --resume`.

## 9. Više modela (opcija)

Ako korisnik ima i Gemini (Antigravity CLI, `agy`) ili Codex, orkestrator može dio posla
dati njima. Novi panel s drugim alatom:
```bash
CG_TOOL=codex CG_EFFORT=high claude-grid-add.sh       # Codex panel u slobodnom stolu
CG_TOOL=agy claude-grid-add.sh                        # Gemini panel
CG_TOOL=claude CG_MODEL=sonnet claude-grid-add.sh     # jeftiniji Claude za lakši posao
```
Pravilo: težak i rizičan posao najjačem modelu, mehanički (preimenovanje, testovi po uzoru)
jeftinijem. Provjeru rezultata uvijek radi orkestrator, ne radnik.

## 10. Dozvole

Autor radi s `--permission-mode auto`: Claude sam radi uobičajene stvari, a pita za rizične.
`--dangerously-skip-permissions` isključuje svaku provjeru i ne preporučuje se.
Postavka je `CLAUDE_GRID_FLAGS` u `~/.config/claudegrid/config` (vidi `INSTALL.md`, korak 6).

---

## Predložak za korisnikov CLAUDE.md

Claude: kad je instalacija gotova, pitaj korisnika za projekt, izmjeri vruću listu
(naredba u točki 3), pa u **glavnom repou** projekta napiši `CLAUDE.md` po ovom predlošku.
Pokaži mu ga prije spremanja.

```markdown
# <Ime projekta>: kako radimo

Radimo kroz Claude Grid. Glavni repo (<putanja>) drži čist `main` i u njemu se ne piše kod;
tu sjedi orkestrator (`orkestrator <putanja>`). Svaki panel je u svom stolu (<ime>-wtN).

## Kad kažem što planiram
Prije koda vrati plan grida: (1) broj panela i naredba, (2) po panelu slug, datoteke koje
posjeduje, datoteke koje ne smije dirati i tekst za zalijepiti, (3) redoslijed slijetanja,
(4) što ne ide paralelno i zbog kojih datoteka. Paralelno odlučuju datoteke, ne teme.

## Pravila
1. `sp-name <tema>` prvo; nikad `git switch -c`.
2. `main` se spaja u granu; `main` ide naprijed samo `--ff-only`. Bez `--no-verify`.
3. `git merge main` odmah kad nešto sleti, u svim aktivnim stolovima.
4. Svježi stol: <naredba za ovisnosti, npr. npm install>.

## Gate prije commita
<npr. npx tsc --noEmit && npm test>   (u panelu: sp-gate-slot <gate>)

## Vruća lista (serijski resurs, ne dirati paralelno)
<5 do 10 datoteka iz git log mjerenja>
```
