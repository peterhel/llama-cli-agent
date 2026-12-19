#!/usr/bin/env bash
# Tester för chunk-CLI:t. Kör: bash test_chunk.sh
set -u
CHUNK=$(cd "$(dirname "$0")" && pwd)/chunk
fail=0
ok()   { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

T=$(mktemp -d)
cd "$T"
export CHUNK_DIR=chunks

# tom kö och inget planerat => felar med planera-först-direktiv (så modellen inte letar med ls)
ok "next utan plan ber om planering" '"$CHUNK" next 2>&1 | grep -qi "planera"'
ok "next utan plan felar (exit!=0)"  '! "$CHUNK" next >/dev/null 2>&1'

# add numrerar från 01 och i ordning
"$CHUNK" add setup "installera verktyg" >/dev/null
"$CHUNK" add "obtain apk" >/dev/null   # slug med mellanslag
"$CHUNK" add recon <<<"flera\nrader via stdin" >/dev/null
ok "add gav 01_setup.md"          '[ -f chunks/01_setup.md ]'
ok "slug saneras (mellanslag→-)"  '[ -f chunks/02_obtain-apk.md ]'
ok "tredje blev 03_recon.md"      '[ -f chunks/03_recon.md ]'
ok "text-arg hamnade i filen"     'grep -q "installera verktyg" chunks/01_setup.md'
ok "stdin hamnade i filen"        'grep -q "stdin" chunks/03_recon.md'

# list
ok "list räknar 3 kvar"           '"$CHUNK" list | grep -q "kvar: 3"'
ok "list visar 01_setup"          '"$CHUNK" list | grep -q "\[ \] 01_setup.md"'

# next serverar lägsta numret och visar innehåll
ok "next pekar på 01_setup"       '"$CHUNK" next | grep -q "=== chunks/01_setup.md"'
ok "next visar innehållet"        '"$CHUNK" next | grep -q "installera verktyg"'

# symlänk next_chunk.md -> aktuellt steg (välkänd sökväg, ingen letning), exkluderad från kön
ok "next_chunk.md är symlänk"      '[ -L chunks/next_chunk.md ]'
ok "symlänk pekar på huvudet (01)" '[ "$(readlink chunks/next_chunk.md)" = "01_setup.md" ]'
ok "symlänk ger huvudets innehåll" 'grep -q "installera verktyg" chunks/next_chunk.md'
ok "symlänk räknas inte som chunk" '[ "$("$CHUNK" list | grep -o "kvar: [0-9]*")" = "kvar: 3" ]'

# done utan namn flyttar nästa (01), sedan serverar next 02
"$CHUNK" done >/dev/null
ok "01 flyttad till done/"        '[ -f chunks/done/01_setup.md ] && [ ! -f chunks/01_setup.md ]'
ok "symlänk följer done (->02)"    '[ "$(readlink chunks/next_chunk.md)" = "02_obtain-apk.md" ]'
ok "next pekar nu på 02"          '"$CHUNK" next | grep -q "02_obtain-apk.md"'
ok "done-räknaren är 1"           '[ "$("$CHUNK" list | grep -o "klara: [0-9]*")" = "klara: 1" ]'

# nästa add fortsätter numreringen (04), trots att 01 ligger i done/
"$CHUNK" add validate >/dev/null
ok "numrering hoppar inte om (04)" '[ -f chunks/04_validate.md ]'

# done med namn (substring) och read
"$CHUNK" done obtain >/dev/null
ok "done <substring> flyttade 02" '[ -f chunks/done/02_obtain-apk.md ]'
ok "read visar radnummer"         '"$CHUNK" read 03_recon | grep -qE "^ *1[[:space:]]"'

# done på tom kö felar, okänt namn felar
"$CHUNK" done >/dev/null; "$CHUNK" done >/dev/null  # töm 03,04
ok "symlänk borta när kön tom"      '[ ! -e chunks/next_chunk.md ]'
ok "next när allt klart: avklarade" '"$CHUNK" next | grep -qi "avklarade"'
ok "next när allt klart: exit 0"    '"$CHUNK" next >/dev/null'
ok "done på tom kö ger fel"       '! "$CHUNK" done 2>/dev/null'
ok "okänt namn ger fel"           '! "$CHUNK" done finnsinte 2>/dev/null'
ok "okänt kommando ger fel"       '! "$CHUNK" blaha 2>/dev/null'

# ---- regressionstester för noways fynd ----

# [FEL 1] numerisk ordning: 100 ska komma efter 99, inte efter 1
R=$(mktemp -d); CHUNK_DIR=$R/c; mkdir -p "$CHUNK_DIR"
: > "$CHUNK_DIR/98_a.md"; : > "$CHUNK_DIR/100_c.md"; : > "$CHUNK_DIR/99_b.md"
ok "next serverar 98 före 100"    'CHUNK_DIR=$CHUNK_DIR "$CHUNK" next | grep -q "=== $CHUNK_DIR/98_a.md"'
ok "list listar 98,99,100 i ordning" '[ "$(CHUNK_DIR=$CHUNK_DIR "$CHUNK" list | grep -o "[0-9]*_[abc].md" | tr "\n" " ")" = "98_a.md 99_b.md 100_c.md " ]'
rm -rf "$R"

# deterministisk ordning för hand-skapade dubbletter av samma nummer (03_decompile + 03_decompile_1a)
R=$(mktemp -d); CHUNK_DIR=$R/c; mkdir -p "$CHUNK_DIR"
: > "$CHUNK_DIR/04_capture.md"; : > "$CHUNK_DIR/03_decompile.md"
: > "$CHUNK_DIR/03_decompile_1a.md"; : > "$CHUNK_DIR/03_decompile_4a.md"
ok "underchunkar: 03 före 03_1a före 04" '[ "$(CHUNK_DIR=$CHUNK_DIR "$CHUNK" list | grep -o "0[0-9]_[a-z_0-9]*.md" | tr "\n" " ")" = "03_decompile.md 03_decompile_1a.md 03_decompile_4a.md 04_capture.md " ]'
ok "next väljer 03_decompile deterministiskt" 'CHUNK_DIR=$CHUNK_DIR "$CHUNK" next | grep -q "=== $CHUNK_DIR/03_decompile.md"'
rm -rf "$R"

# [FRÅGA 2] numreringen tar hänsyn till högsta numret som bara finns i done/
R=$(mktemp -d); export CHUNK_DIR=$R/c; mkdir -p "$CHUNK_DIR/done"
: > "$CHUNK_DIR/02_x.md"; : > "$CHUNK_DIR/done/05_y.md"   # högsta (05) bara i done/
"$CHUNK" add z >/dev/null
ok "next-num ser done/ (blev 06)" '[ -f "$CHUNK_DIR/06_z.md" ]'
rm -rf "$R"; unset CHUNK_DIR; export CHUNK_DIR=chunks; cd "$T"

# [FEL 6] done på redan-flyttad chunk ger fel (inte falskt "klar")
R=$(mktemp -d); export CHUNK_DIR=$R/c; mkdir -p "$CHUNK_DIR"
"$CHUNK" add once >/dev/null; "$CHUNK" done once >/dev/null
ok "done på redan-klar chunk felar" '! "$CHUNK" done once 2>/dev/null'
ok "filen ligger kvar i done/"      '[ -f "$CHUNK_DIR/done/01_once.md" ]'
rm -rf "$R"

# [FRÅGA 7] done kan inte flytta filer utanför kön via ../
R=$(mktemp -d); export CHUNK_DIR=$R/c; mkdir -p "$CHUNK_DIR"
: > "$R/LOG.md"; "$CHUNK" add real >/dev/null
ok "done ../LOG.md felar"          '! "$CHUNK" done ../LOG.md 2>/dev/null'
ok "LOG.md orörd utanför kön"      '[ -f "$R/LOG.md" ]'
rm -rf "$R"

# [FRÅGA 4] glob-metatecken i namn tolkas literalt, matchar inte allt
R=$(mktemp -d); export CHUNK_DIR=$R/c; mkdir -p "$CHUNK_DIR"
"$CHUNK" add alpha >/dev/null; "$CHUNK" add beta >/dev/null
ok "read '*' matchar inte via glob" '! "$CHUNK" read "*" 2>/dev/null'
rm -rf "$R"; unset CHUNK_DIR; export CHUNK_DIR=chunks; cd "$T"

rm -rf "$T"
[ "$fail" = 0 ] && echo "ALLA TESTER OK" || echo "NÅGOT TEST MISSLYCKADES"
exit "$fail"
