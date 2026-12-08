%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(context, [ normalize_case_context/2, normalize_counted_noun_context/2,
                     normalize_counted_nouns/2, normalize_ordinal_triggers/2,
                     normalize_compounds/2, preceding_word/2, case_name/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/patterns').
:- use_module('../lib/numbers').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/context.rs: grammatical case from prepositions and nouns,
    counted nouns, ordinal triggers ("3 клас"), compounds ("5-річний"). */

%  The crate's case names -> ours.
case_name(gen, gen).
case_name(dat, dat).
case_name(instr, ins).
case_name(prep, loc).

ncase(N, CrateCase, Cs) :- case_name(CrateCase, C), nw_case(N, m, C, Cs).

prep_case("близько", gen). prep_case("менше", gen). prep_case("більше", gen).
prep_case("серед", gen).   prep_case("від", gen).   prep_case("до", gen).
prep_case("із", gen).      prep_case("з", instr).   prep_case("без", gen).
prep_case("після", gen).   prep_case("протягом", gen). prep_case("впродовж", gen).
prep_case("упродовж", gen). prep_case("перед", instr). prep_case("між", instr).
prep_case("над", instr).   prep_case("під", instr). prep_case("при", prep).
prep_case("к", dat).       prep_case("о", prep).    prep_case("об", prep).

cx_num(M, I, N) :- m_cap(M, I, D), number_chars(N, D).

normalize_case_context(T0, Out) :-
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(Понад|понад)\\s+(\\d+)(?!\\d)", T0, cx_ponad, T1),
    re_sub("(^|[\\s(\\[{:;,.!?])((?:З|з))\\s+(\\d+)\\s+([^\\s,.;:!?]+)", T1, cx_quant_gen, T2),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(Після|після|До|до|Від|від|Без|без)\\s+(більш|менш)\\s+ніж\\s+(\\d+)(?!\\d)", T2, cx_comparative, T3),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])([Зз])\\s+(\\d+)\\s+([а-яєіїґ']{3,}(?:ами|ями|ма))(?![А-Яа-яЄєІіЇїҐґ])", T3, cx_instrumental, T4),
    re_sub("(^|[\\s(\\[{:;,.!?])(У|у|В|в|На|на)\\s+(\\d+)\\s+([^\\s,.;:!?]+)", T4, cx_loc_adj, T5),
    pattern(case_prep, CP), re_sub(CP, T5, cx_case_prep, T6),
    pattern(oblique, OB), re_sub_flags(OB, [i], T6, cx_oblique, Out).

cx_ponad(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), cx_num(M, 3, N), nw(N, W0),
    ( append("тисяча ", Rest, W0) -> append("тисячу ", Rest, W) ; W = W0 ),
    cat([A, P, " ", W], R).

cx_quant_gen(M, R) :-
    m_cap(M, 4, Noun), lower(Noun, L),
    (   ( append(_, "ів", L) ; append(_, "їв", L) )
    ->  m_cap(M, 1, A), m_cap(M, 2, P), cx_num(M, 3, N), ncase(N, gen, W),
        cat([A, P, " ", W, " ", Noun], R)
    ;   m_whole(M, R)
    ).

cx_comparative(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), m_cap(M, 3, Q), cx_num(M, 4, N), ncase(N, gen, W),
    cat([A, P, " ", Q, " ніж ", W], R).

cx_instrumental(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), cx_num(M, 3, N), m_cap(M, 4, Noun), ncase(N, instr, W),
    cat([A, P, " ", W, " ", Noun], R).

cx_loc_adj(M, R) :-
    cx_num(M, 3, N), m_cap(M, 4, Adj), lower(Adj, L),
    (   N =\= 1, member(S, ["ому", "ьому", "ій", "их"]), append(_, S, L)
    ->  m_cap(M, 1, A), m_cap(M, 2, P), ncase(N, prep, W), cat([A, P, " ", W, " ", Adj], R)
    ;   m_whole(M, R)
    ).

cx_case_prep(M, R) :-
    m_cap(M, 2, P0), lower(P0, P),
    (   prep_case(P, Case)
    ->  (   m_matched(M, 4), Case \== gen -> m_whole(M, R)
        ;   m_cap(M, 1, A), cx_num(M, 3, N), ncase(N, Case, W),
            cat([A, P0, " ", W], R0),
            (   m_matched(M, 4)
            ->  m_cap(M, 4, U), m_cap(M, 5, Dot), atom_chars(UA, U),
                (   unit(UA, _, _, Many, GenSg, _)
                ->  ( N mod 10 =:= 1, N mod 100 =\= 11 -> F = GenSg ; F = Many ),   % "сорока одного кілометра"
                    cat([R0, " ", F, Dot], R)
                ;   m_whole(M, R) )
            ;   R = R0
            )
        )
    ;   m_whole(M, R)
    ).

cx_oblique(M, R) :-
    m_cap(M, 4, Noun), lower(Noun, L),
    (   counted_oblique(L, Case)
    ->  m_cap(M, 1, A), m_cap(M, 2, P), cx_num(M, 3, N), ncase(N, Case, W), cat([A, P, " ", W, " ", Noun], R)
    ;   m_whole(M, R)
    ).

% ---------------------------------------------------------------------------

counted(LowerNoun, One, Few, Many, G) :- atom_chars(A, LowerNoun), noun(A, One, Few, Many, G), !.

normalize_counted_noun_context(T0, Out) :-
    pattern(counted_ponad, P1), re_sub(P1, T0, cn_ponad, T1),
    pattern(counted_genitive, P2), re_sub(P2, T1, cn_genitive, Out).

cn_ponad(M, R) :-
    m_cap(M, 4, Noun0), lower(Noun0, Noun),
    (   counted(Noun, One, Few, Many, G)
    ->  m_cap(M, 1, A), m_cap(M, 2, P), cx_num(M, 3, N), nw_g(N, G, W), plural_form(N, One, Few, Many, F),
        cat([A, P, " ", W, " ", F], R)
    ;   m_whole(M, R)
    ).

cn_genitive(M, R) :-
    m_cap(M, 4, Noun0), lower(Noun0, Noun), cx_num(M, 3, N),
    (   counted(Noun, _, _, Many, _), prefers_many_after_genitive(N)
    ->  m_cap(M, 1, A), m_cap(M, 2, P), ncase(N, gen, W), cat([A, P, " ", W, " ", Many], R)
    ;   m_whole(M, R)
    ).

prefers_many_after_genitive(N) :-
    M10 is N mod 10, M100 is N mod 100,
    ( M10 =:= 0 -> true ; M10 >= 5 -> true ; M100 >= 11, M100 =< 14 ).

normalize_counted_nouns(T0, Out) :-
    pattern(counted_nouns, P), re_sub_flags(P, [i], T0, cn_count, Out).

cn_count(M, R) :-
    m_cap(M, 3, Noun0), lower(Noun0, Noun), cx_num(M, 2, N),
    (   counted(Noun, One, Few, Many, G),
        \+ ( One == "стаття", m_prefix(M, Pre), preceding_word(Pre, PW),
             memberchk(PW, ["частина", "пункт", "розділ", "параграф", "глава"]) )
    ->  m_cap(M, 1, A), nw_g(N, G, W), plural_form(N, One, Few, Many, F), cat([A, W, " ", F], R)
    ;   m_whole(M, R)
    ).

%  The last word of the text before (after spaces and ([{,;: ).
preceding_word(Prefix, W) :-
    lower(Prefix, L), reverse(L, R0), drop_trailing_ws(R0, R1),
    take_until_boundary(R1, RW), reverse(RW, W).
drop_trailing_ws([C|Cs], R) :- space_char(C), !, drop_trailing_ws(Cs, R).
drop_trailing_ws(Cs, Cs).
take_until_boundary([C|Cs], [C|W]) :- \+ memberchk(C, " \t\n\r([{,;:"), !, take_until_boundary(Cs, W).
take_until_boundary(_, []).

% ---------------------------------------------------------------------------
% Ordinal triggers: "3 клас" -> "третій клас", "5 класу" -> "п'ятого класу"
% ---------------------------------------------------------------------------

normalize_ordinal_triggers(T0, Out) :-
    re_sub_flags("(^|[^\\dА-Яа-яЄєІіЇїҐґ])(\\d{1,2})\\s+(класу)(?![А-Яа-яЄєІіЇїҐґ])", [i], T0, ot_class_gen, T1),
    re_sub_flags("(^|[^\\d])(\\d{1,4})\\s+(місце|село|місто|століття|ст|клас|курс|раунд|сезон|етап|тур|том|під'їзд|поверх|група|квартира|сторінка)(?![А-Яа-яЄєІіЇїҐґ])",
                 [i], T1, ot_trigger, Out).

ot_class_gen(M, R) :-
    cx_num(M, 2, N),
    (   N =:= 0 -> m_whole(M, R)
    ;   m_cap(M, 1, A), m_cap(M, 3, Noun), ord_w(N, gen, W), cat([A, W, " ", Noun], R)
    ).

ot_trigger(M, R) :-
    m_cap(M, 3, Noun), lower(Noun, L),
    (   trigger_form(L, F)
    ->  m_cap(M, 1, A), cx_num(M, 2, N), ord_w(N, F, W), cat([A, W, " ", Noun], R)
    ;   m_whole(M, R)
    ).

trigger_form("місце", nom_n). trigger_form("село", nom_n). trigger_form("місто", nom_n).
trigger_form("століття", nom_n). trigger_form("ст", nom_n). trigger_form("клас", nom_m).
trigger_form("курс", nom_m). trigger_form("раунд", nom_m). trigger_form("сезон", nom_m).
trigger_form("етап", nom_m). trigger_form("тур", nom_m). trigger_form("том", nom_m).
trigger_form("під'їзд", nom_m). trigger_form("поверх", nom_m). trigger_form("група", nom_f).
trigger_form("квартира", nom_f). trigger_form("сторінка", nom_f).

% ---------------------------------------------------------------------------
% Compounds: "5-річний" -> "п'ятирічний"
% ---------------------------------------------------------------------------

normalize_compounds(T0, Out) :-
    re_sub("(^|[^\\d])(\\d+)-(?!(?:ого|ому|ший|ими|ий|ої|им|ім|ою|ій|ше|ша|ге|га|тє|тя|го|му|й|м|а|у|е|х|ю|ї|і)(?:[^А-Яа-яЄєІіЇїҐґ]|$))([^0-9A-Za-z\\s,.;:!?()]+)",
           T0, compound, Out).

compound(M, R) :-
    m_cap(M, 1, A), cx_num(M, 2, N), m_cap(M, 3, Tail),
    nw(N, W), words(W, Ws), maplist(compound_piece, Ws, Ps), append(Ps, Prefix),
    cat([A, Prefix, Tail], R).

compound_piece(W, P) :-
    (   compound_prefix_word(W, P0) -> P = P0
    ;   number_words_gen(W, P0) -> P = P0
    ;   P = W
    ).
compound_prefix_word(W, P) :- combining(W, P), !.
number_words_gen(W, G) :- case_form(W, G, _, _, _), !.
