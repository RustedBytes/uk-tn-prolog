:- encoding(utf8).
/*  SWI-Prolog front end: strings in, strings out, lexicons loaded from data/.

    normalize(+Text, -Spoken)                  default options
    normalize_preset(+Preset, +Text, -Spoken)  default | tts_friendly | conservative | search_indexing
    normalize_with(+Options, +Text, -Spoken)   Options: [range_style=from_to, ...]
    denormalize(+Spoken, -Text)                inverse normalization (ITN), checked
                                               against the default and tts_friendly presets
    denormalize_preset(+Preset, +Spoken, -Text) ITN checked against one preset only
    normalize_batch(+Options, +Texts, -Outs)   in parallel, one thread per CPU
    denormalize_batch(+Texts, -Outs)
    denormalize_asr(+Spoken, -Text)            ITN for speech recognizer output
    denormalize_asr(+Options, +Spoken, -Text)  Options: [fillers(drop)]

    The rules live in pipeline.pl, passes/ and lib/; they also run unchanged
    on Scryer Prolog inside Rust (see rust/).
*/
:- module(tn, [ normalize/2, normalize_preset/3, normalize_with/3, denormalize/2, denormalize_preset/3,
                normalize_batch/3, denormalize_batch/2, warm_up/0,
                denormalize_asr/2, denormalize_asr/3,
                flag_uncertain/2, flag_uncertain_with/3, load_lexicons/0 ]).
:- use_module(lib/lexicon).
:- use_module(passes/uncertainty, [flag_uncertain/3 as flag_core]).
:- use_module(pipeline).
:- use_module(itn).

normalize(In, Out) :- normalize_with([], In, Out).

normalize_preset(Preset, In, Out) :- preset_options(Preset, O), normalize_with(O, In, Out).

normalize_with(Opts0, In, Out) :-
    ensure_lexicon,
    maplist(opt_chars, Opts0, Opts),
    string_chars(In, Cs),
    tn_normalize(Opts, Cs, Os),
    string_chars(Out, Os).

%  Options may carry strings (vocabulary pairs, ASR words); the core wants chars.
opt_chars(vocabulary=Ps0, vocabulary=Ps) :- !,
    maplist([K0-V0, K-V]>>(text_chars(K0, K1), lower_chars(K1, K), text_chars(V0, V)), Ps0, Ps).
opt_chars(asr_vocabulary=Ws0, asr_vocabulary=Ws) :- !, maplist(text_chars, Ws0, Ws).
opt_chars(O, O).
text_chars(T, Cs) :- ( is_list(T) -> Cs = T ; string_chars(T, Cs) ).
lower_chars(Cs, Ls) :- maplist([C, L]>>(downcase_atom(C, L0), atom_chars(L0, [L])), Cs, Ls).

%  flag_uncertain(+Text, -Spans): span(Start, Stop, Text, Reason, Category, Severity),
%  UTF-8 byte offsets like the crate's UncertainSpan.
flag_uncertain(In, Spans) :- flag_with(none, In, Spans).
flag_uncertain_with(Opts0, In, Spans) :- maplist(opt_chars, Opts0, Opts), flag_with(Opts, In, Spans).
flag_with(Opts, In, Spans) :-
    ensure_lexicon, string_chars(In, Cs), flag_core(Opts, Cs, Spans0),
    maplist([span(S, E, T, R, C, V), span(S, E, TS, RS, C, V)]>>(string_chars(TS, T), string_chars(RS, R)), Spans0, Spans).

denormalize(In, Out) :- ensure_lexicon, string_chars(In, Cs), itn_chars(Cs, Os), string_chars(Out, Os).
%  denormalize_asr(+Spoken, -Text), denormalize_asr(+Options, +Spoken, -Text):
%  ITN for speech recognizer output (see itn.pl); Options: [fillers(drop)].
denormalize_asr(In, Out) :- denormalize_asr([], In, Out).
denormalize_asr(Opts, In, Out) :-
    ensure_lexicon, string_chars(In, Cs), itn_asr_chars(Opts, Cs, Os), string_chars(Out, Os).

denormalize_preset(P, In, Out) :-
    ensure_lexicon, string_chars(In, Cs), itn_chars([P], Cs, Os), string_chars(Out, Os).

% ---------------------------------------------------------------------------
% Batches in parallel. Per-call state is thread-local; the indexes that are
% built lazily on first use are built here first, in the calling thread,
% so that worker threads only read them. Each thread compiles the regexes it
% uses once (the compiled-regex store is per thread).
% ---------------------------------------------------------------------------

normalize_batch(Opts, Texts, Outs) :-
    warm_up, concurrent_maplist(normalize_with(Opts), Texts, Outs).

denormalize_batch(Texts, Outs) :-
    warm_up, concurrent_maplist(denormalize, Texts, Outs).

:- dynamic warmed/0.
warm_up :-
    (   warmed -> true
    ;   ensure_lexicon,
        asr:asr_ensure_ix, asr:en_ensure_ix, asr:multiword_builtins(_),
        itn:it_ensure_index,
        ignore(numbers:thousand_prefix_ix([], _)),
        ignore(currency:cur_symbol_start([x])),
        ignore(pipeline:dotted_abbreviation([x, ('.')])),
        forall(member(T, ["Ціна 1 км.", "$5 і 12.03.2024 о 14:30, Google", "Ціна 2 тис. грн."]),
               ( normalize(T, _), normalize_with([input_tolerance=asr], T, _) )),
        denormalize("п'ять кілограмів", _),
        assertz(warmed)
    ).

% ---------------------------------------------------------------------------
% Lexicons: data/*.tsv from RustedBytes/ukrainian-tn
% ---------------------------------------------------------------------------

:- dynamic loaded/0.

ensure_lexicon :- ( loaded -> true ; load_lexicons ).

load_lexicons :-
    retractall(loaded),
    forall(lexicon_spec(File, Functor, Kinds, _),
           ( length(Kinds, Arity), functor(H, Functor, Arity), retractall(lexicon:H),
             data_file(File, Path),
             forall(tsv_row(Path, Kinds, Row), ( T =.. [Functor|Row], assertz(lexicon:T) )) )),
    build_index,
    retractall(itn:it_index_built), retractall(warmed),
    assertz(loaded).

data_file(Name, F) :-
    source_file(tn:normalize(_, _), Here), file_directory_name(Here, Dir),
    atomic_list_concat([Dir, '/data/', Name], F).

%  A row: atom columns as atoms, the rest as char lists. Header and comments skipped.
tsv_row(File, Kinds, Row) :-
    % read_string/3 rather than library(readutil): its foreign helper does not
    % load when libswipl is embedded without global symbols (Python).
    setup_call_cleanup(open(File, read, In, [encoding(utf8)]), read_string(In, _, S), close(In)),
    split_string(S, "\n", "\r", Lines),
    lexicon_header(File, Header),
    member(L, Lines), L \== "", \+ sub_string(L, 0, 1, _, "#"),
    split_string(L, "\t", "", Fields),
    Fields = [K|_], K \== Header,
    length(Kinds, N), length(Fields, N),
    maplist(convert_field, Kinds, Fields, Row).

lexicon_header(File, H) :- file_base_name(File, B), lexicon_spec(B, _, _, HC), string_chars(H, HC).

convert_field(atom, F, A) :- atom_string(A, F).
convert_field(chars, F, Cs) :- string_chars(F, Cs).
