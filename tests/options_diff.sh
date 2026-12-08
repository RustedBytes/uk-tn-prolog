#!/bin/bash
# options_diff.sh INPUTS : runs a set of option combinations through refcli and Prolog
# (SWI by default; set SCRYER_CLI to the rust/ uk_tn example to test the Scryer engine)
IN=$1; REF=${REFCLI:-$(dirname $0)/../../refcli/target/release/refcli}; DIR=$(dirname $0)
SPECS=(
 "opt:colon=ratio" "opt:colon=clock" "opt:order=month_day_year" "opt:order=preserve_ambiguous"
 "opt:currency=preserve_ambiguous" "opt:quote=guillemets" "opt:quote=straight" "opt:quote=strip"
 "opt:range=from_to,phone=digit_by_digit" "opt:date=spoken" "opt:symbols=preserve" "opt:validate=false"
 "opt:thousands=false" "opt:network=false" "opt:homoglyphs=false,translit=false" "opt:acronyms=false,spell=false"
 "opt:english=false" "opt:tolerance=asr" "opt:tolerance=asr,asrvocab=автентифікація;ідентифікатор;вай-фай;кібербезпека"
 "opt:vocab=Google:гуголь;Acme:акме" "opt:preset=tts,colon=clock,order=month_day_year"
 "flagopt:order=day_month_year" "flagopt:colon=clock" "flagopt:currency=preserve_ambiguous" "flagopt:tolerance=asr"
)
total=0; bad=0
for S in "${SPECS[@]}"; do
  $REF "$S" < $IN > /tmp/od_ref.txt
  if [ -n "$SCRYER_CLI" ]; then $SCRYER_CLI "$S" < $IN > /tmp/od_pl.txt 2>/tmp/od_err.txt
  else LANG=C.UTF-8 swipl $DIR/batch_opt.pl "$S" < $IN > /tmp/od_pl.txt 2>/tmp/od_err.txt; fi
  r=$(python3 -c "
a=open('$IN').read().split('\n'); r=open('/tmp/od_ref.txt').read().split('\n'); p=open('/tmp/od_pl.txt').read().split('\n')
n=len([x for x in a if x]); bad=[(a[i],r[i],p[i]) for i in range(n) if r[i]!=p[i]]
print(n, len(bad))
for x,y,z in bad[:3]: print('  IN: ',x,'\n  REF:',y,'\n  PL: ',z)
")
  echo "$S: $r"
done
