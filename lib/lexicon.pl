%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(lexicon, [ lexicon_spec/4, unit/6, noun/5, abbreviation/2, acronym/2, brand/2,
                     english_word/2, counted_oblique/2, currency/13, finance_unit/6,
                     user_vocabulary/2, asr_word/1, build_index/0, unit_ix/4 ]).
:- set_prolog_flag(double_quotes, chars).
%  SWI loads the lexicons with assertz (tn.pl). The Rust loader compiles them,
%  and unit_ix/4 too, as static facts: Scryer looks dynamic facts up slowly.
:- dynamic(unit/6).
:- dynamic(noun/5).
:- dynamic(abbreviation/2).
:- dynamic(acronym/2).
:- dynamic(brand/2).
:- dynamic(english_word/2).
:- dynamic(counted_oblique/2).
:- dynamic(currency/13).
:- dynamic(finance_unit/6).
:- dynamic(unit_ix/4).
%% END SWI HEADER
/*  The lexicons of the ukrainian-tn crate, as facts. Every field is a list of
    chars except the columns marked atom. The SWI front end (tn.pl) reads the
    TSV files; the Rust crate generates the same facts at build time from
    this spec (rust/src/lib.rs keeps a copy of the table). */

%  lexicon_spec(File, Functor, ColumnKinds, Header)
lexicon_spec('units.tsv',           unit,            [atom, chars, chars, chars, chars, atom], "key").
lexicon_spec('counted_nouns.tsv',   noun,            [atom, chars, chars, chars, atom], "key").
lexicon_spec('abbreviations.tsv',   abbreviation,    [chars, chars], "key").
lexicon_spec('acronyms.tsv',        acronym,         [chars, chars], "acronym").
lexicon_spec('brands.tsv',          brand,           [chars, chars], "latin").
lexicon_spec('english_words.tsv',   english_word,    [chars, chars], "latin").
lexicon_spec('counted_oblique.tsv', counted_oblique, [chars, atom], "key").
lexicon_spec('currencies.tsv',      currency,        [atom, chars, chars, chars, chars, chars, atom,
                                                      chars, chars, chars, atom, atom, atom], "code").
lexicon_spec('finance_units.tsv',   finance_unit,    [atom, chars, chars, chars, chars, atom], "code").

:- dynamic(user_vocabulary/2).
:- dynamic(asr_word/1).

%  unit_ix(FormAtom, Column, Key, Gender): one row per word form of a unit,
%  so ITN can look a unit up by the word it heard.
build_index :-
    retractall(unit_ix(_, _, _, _)),
    (   unit(K, One, Few, Many, GenSg, G),
        member(Col-Form, [one-One, few-Few, many-Many, gen_sg-GenSg]),
        atom_chars(A, Form),
        assertz(unit_ix(A, Col, K, G)),
        fail
    ;   true
    ).
