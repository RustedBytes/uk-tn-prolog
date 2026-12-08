%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(ordinals, [ normalize_ordinals/2, normalize_quarters/2, normalize_page_ranges/3,
                      normalize_section_ranges/3, read_dotted/2, roman_int/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/numbers').
:- use_module(structural).
:- use_module(context).
:- use_module('../lib/readers').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/ordinals.rs: centuries, "5-й", Roman numerals, quarters,
    page and section ranges. Crate form names: prep = locative. */


roman_int(Cs, N) :- roman_value(Cs, N).

cyr_roman_value(T, N) :-
    ( memberchk('Х', T) ; memberchk('І', T) ), !,
    maplist(cyr_lat, T, L), roman_valid(L), roman_int(L, N).
cyr_only_value(T, N) :- ( memberchk('Х', T) ; memberchk('І', T) ), !, maplist(cyr_lat, T, L), roman_valid(L), roman_int(L, N).
cyr_lat(C, L) :- ( C == 'Х' -> L = 'X' ; C == 'І' -> L = 'I' ; L = C ).

trailing_word(Text, W) :- lower(Text, L), reverse(L, R0), tw_drop(R0, R1), tw_take(R1, RW), reverse(RW, W).
tw_drop([C|Cs], R) :- space_char(C), !, tw_drop(Cs, R).
tw_drop(Cs, Cs).
tw_take([C|Cs], [C|W]) :- \+ memberchk(C, " \t\n"), !, tw_take(Cs, W).
tw_take(_, []).

normalize_ordinals(T0, Out) :-
    Roman = "(?:Х|І|X|I|V|M|C|D|L){1,8}", Noun = "(ст\\.|століття|столітті|сторіччя|сторіччі)",
    append(["(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])(", Roman, ")\\s*(?:-|–|—)\\s*(", Roman, ")\\s*", Noun, "(?![А-Яа-яЄєІіЇїҐґ])"], P1),
    re_sub(P1, T0, or_cyr_century_range, T1),
    append(["(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])(", Roman, ")\\s*", Noun, "(?![А-Яа-яЄєІіЇїҐґ])"], P2),
    re_sub(P2, T1, or_cyr_century, T2),
    append(["(Протягом|протягом|Впродовж|впродовж|Упродовж|упродовж)\\s+(", Roman, ")\\s+та\\s+початку"], P3),
    re_sub(P3, T2, or_bare_century, T3),
    re_sub("(\\d+)(?:-|–|—)(ого|ому|ший|ими|ий|ої|им|ім|ою|ій|ше|ша|ге|га|тє|тя|го|му|й|м|а|у|е|х|ю|ї|і)(?![А-Яа-яЄєІіЇїҐґ])", T3, or_suffix, T4),
    re_sub("(^|[^A-Za-z])([MDCLXVI]{1,6})\\s*(?:-|–|—)\\s*([MDCLXVI]{1,6})\\s*(?:ст\\.|століття)(?![А-Яа-яЄєІіЇїҐґ])", T4, or_roman_pair(nom_n, "століття"), T5),
    re_sub("(^|[^A-Za-z])([MDCLXVI]{1,6})\\s*(?:-|–|—)\\s*([MDCLXVI]{1,6})\\s*(розд\\.|розділ)(?![А-Яа-яЄєІіЇїҐґ])", T5, or_roman_pair(nom_m, "розділ"), T6),
    re_sub("(^|[^A-Za-z])([MDCLXVI]{1,6})\\s*(?:ст\\.|століття)(?![А-Яа-яЄєІіЇїҐґ])", T6, or_roman_century, T7),
    re_sub_flags("(^|[^A-Za-z])([MDCLXVI]{1,6})\\s+(група|групи)(?![А-Яа-яЄєІіЇїҐґ])", [i], T7, or_roman_group, T8),
    re_sub("\\b[MDCLXVI]{2,}\\b", T8, or_bare_roman, Out).

or_cyr_century_range(M, R) :-
    m_cap(M, 2, A), m_cap(M, 3, B),
    (   cyr_only_value(A, N1), cyr_only_value(B, N2)
    ->  m_cap(M, 1, P), m_prefix(M, Pre), append(Pre, P, PP), trailing_word(PP, W), m_cap(M, 4, Noun),
        ( append("сторіч", _, Noun) -> Sor = true ; Sor = false ),
        (   ( W == "у" ; W == "в" ; Noun == "столітті" ; Noun == "сторіччі" )
        ->  ow(N1, prep, O1), ow(N2, prep, O2),
            ( Sor == true -> NW = " сторіччях" ; NW = " століттях" ),
            cat([P, O1, "–", O2, NW], R)
        ;   ow(N1, gen, O1), ow(N2, gen, O2),
            ( Sor == true -> NW = "сторіччя" ; NW = "століття" ),
            cat([P, "від ", O1, " до ", O2, " ", NW], R)
        )
    ;   m_whole(M, R)
    ).

or_cyr_century(M, R) :-
    m_cap(M, 2, A),
    (   (   cyr_roman_value(A, N) -> true
        ;   roman_valid(A), roman_int(A, N),                    % Latin "у XXI столітті": the locative
            m_cap(M, 1, P0), \+ last(P0, ('-')), \+ last(P0, '–'), m_prefix(M, Pre0), append(Pre0, P0, PP0),
            trailing_word(PP0, W0), m_cap(M, 3, Noun0), ( W0 == "у" ; W0 == "в" ; Noun0 == "столітті" ; Noun0 == "сторіччі" )
        )
    ->  m_cap(M, 1, P), m_prefix(M, Pre), append(Pre, P, PP), trailing_word(PP, W), m_cap(M, 3, Noun),
        ( ( W == "у" ; W == "в" ; Noun == "столітті" ; Noun == "сторіччі" ) -> Loc = true ; Loc = false ),
        (   Loc == true -> F = prep
        ;   memberchk(W, ["початку", "кінця", "середини", "половини"]) -> F = gen
        ;   F = nom_n
        ),
        (   append("сторіч", _, Noun) -> ( Loc == true -> NW = " сторіччі" ; NW = " сторіччя" )
        ;   Loc == true -> NW = " столітті"
        ;   NW = " століття"
        ),
        ow(N, F, O), cat([P, O, NW], R)
    ;   m_whole(M, R)
    ).

or_bare_century(M, R) :-
    m_cap(M, 2, A),
    (   cyr_roman_value(A, N) -> m_cap(M, 1, P), ow(N, gen, O), cat([P, " ", O, " століття та початку"], R)
    ;   m_whole(M, R)
    ).

or_suffix(M, R) :-
    m_cap(M, 2, S),
    (   suffix_form(S, F) -> m_cap(M, 1, D), number_chars(N, D), ow(N, F, R)
    ;   m_whole(M, R)
    ).

suffix_form("й", nom_m).  suffix_form("ший", nom_m). suffix_form("го", gen).
suffix_form("му", dat).   suffix_form("м", prep).    suffix_form("а", nom_f).
suffix_form("ша", nom_f). suffix_form("га", nom_f).  suffix_form("тя", nom_f).
suffix_form("у", acc_f).  suffix_form("е", nom_n).   suffix_form("ше", nom_n).
suffix_form("ге", nom_n). suffix_form("тє", nom_n).  suffix_form("х", pl).
suffix_form("им", ins).   suffix_form("ім", ins).    suffix_form("ою", ins_f).
suffix_form("ій", loc_f). suffix_form("ими", ins_pl).
suffix_form("ого", gen).  suffix_form("ому", dat).  suffix_form("ий", nom_m).
suffix_form("ої", gen_f). suffix_form("ї", gen_f).   suffix_form("ю", ins_f).   suffix_form("і", nom_pl).

or_roman_pair(F, Noun, M, R) :-
    m_cap(M, 2, A), m_cap(M, 3, B),
    (   roman_valid(A), roman_valid(B)
    ->  roman_int(A, N1), roman_int(B, N2), ow(N1, F, O1), ow(N2, F, O2), m_cap(M, 1, P),
        cat([P, O1, " ", O2, " ", Noun], R)
    ;   m_whole(M, R)
    ).

or_roman_century(M, R) :-
    m_cap(M, 2, A),
    (   roman_valid(A) -> roman_int(A, N), ow(N, nom_n, O), m_cap(M, 1, P), cat([P, O, " століття"], R)
    ;   m_whole(M, R)
    ).

or_roman_group(M, R) :-
    m_cap(M, 2, A), m_cap(M, 3, G),
    (   roman_valid(A)
    ->  roman_int(A, N), lower(G, GL), ( GL == "групи" -> F = gen_f ; F = nom_f ),
        ow(N, F, O), m_cap(M, 1, P), cat([P, O, " ", G], R)
    ;   m_whole(M, R)
    ).

or_bare_roman(M, R) :-
    m_whole(M, T),
    (   \+ memberchk(T, ["CD", "DVD", "MD", "DC", "MC", "MI", "MM", "DI", "DIV", "DVI", "DL", "CLI", "MIX", "CIV", "LCD"]),
        roman_valid(T)
    ->  roman_int(T, N), ow(N, nom_m, R)
    ;   R = T
    ).

% ---------------------------------------------------------------------------
% Quarters: "II кв. 2026", "2-й кв."
% ---------------------------------------------------------------------------

normalize_quarters(T0, Out) :-
    re_sub("(^|[^A-Za-z])([MDCLXVI]{1,6})\\s*(?:кв\\.|квартал)(?:\\s+(\\d{3,4})(?:\\s*р\\.|\\s+року)?)?(?![А-Яа-яЄєІіЇїҐґ])", T0, q_roman, T1),
    re_sub("(^|[^\\d])(\\d{1,2})(?:[-–—]?(?:й|ій))?\\s*(?:кв\\.|квартал)(?:\\s+(\\d{3,4})(?:\\s*р\\.|\\s+року)?)?(?![А-Яа-яЄєІіЇїҐґ])", T1, q_numeric, Out).

q_say(Q, M, Out) :-
    Q >= 1, Q =< 4, ow(Q, nom_m, O), append(O, " квартал", O1),
    (   m_matched(M, 3) -> m_cap(M, 3, Y), number_chars(YN, Y), ow(YN, gen, YW), cat([O1, " ", YW, " року"], Out)
    ;   Out = O1
    ).

q_roman(M, R) :-
    m_cap(M, 2, T),
    (   roman_valid(T), roman_int(T, Q), q_say(Q, M, S) -> m_cap(M, 1, P), append(P, S, R)
    ;   m_whole(M, R)
    ).
q_numeric(M, R) :-
    m_cap(M, 2, D), number_chars(Q, D),
    (   q_say(Q, M, S) -> m_cap(M, 1, P), append(P, S, R) ; m_whole(M, R) ).

% ---------------------------------------------------------------------------
% Pages
% ---------------------------------------------------------------------------

normalize_page_ranges(Style, T0, Out) :-
    re_sub("(^|[\\s,:;])(У|у|В|в)\\s+(\\d+)\\s+(?:т|Т)(?:т|Т)?\\.?([ \\t]*)(?=/)", T0, pg_volumes, T1),
    re_sub_flags("(^|(?:-|—)\\s+)(\\d+)\\s+(?:с|С)\\.(?=\\s*(?::|;|-|—|ISBN|$))", [i], T1, pg_count, T2),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґA-Za-z])(?:стор\\.|Стор\\.|СТОР\\.|с\\.|С\\.|pp?\\.)\\s*(\\d+)\\s*(?:-|−|–|—)\\s*(\\d+)(?!\\d)", [i], T2, pg_range(Style), T3),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґA-Za-z])(?:стор|Стор|СТОР|с|С|pp?)\\.\\s*(\\d+)(?!\\d)", [i], T3, pg_single, Out).

pg_volumes(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), m_cap(M, 3, D), number_chars(N, D), m_cap(M, 4, S),
    nw_case(N, m, loc, W),
    ( N mod 10 =:= 1, N mod 100 =\= 11 -> T = " томі" ; T = " томах" ),
    cat([A, P, " ", W, T, S], R).
pg_count(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, D), number_chars(N, D), nw_g(N, f, W),
    plural_form(N, "сторінка", "сторінки", "сторінок", F),
    ( m_suffix(M, []) -> Dot = "." ; Dot = "" ),
    cat([A, W, " ", F, Dot], R).
pg_range(Style, M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, D1), m_cap(M, 3, D2), number_chars(L, D1), number_chars(H, D2),
    (   Style == from_to
    ->  ow(L, gen_f, O1), ow(H, gen_f, O2), cat([A, "від ", O1, " до ", O2, " сторінки"], R)
    ;   nw(L, W1), nw(H, W2), cat([A, "сторінки ", W1, " ", W2], R)
    ).
pg_single(M, R) :- m_cap(M, 1, A), m_cap(M, 2, D), number_chars(N, D), nw(N, W), cat([A, "сторінка ", W], R).

% ---------------------------------------------------------------------------
% Section ranges: "ст. 5-7", "пп. 1.2-1.4"
% ---------------------------------------------------------------------------

normalize_section_ranges(Style, T0, Out) :-
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґA-Za-z])(пп|підпункти)\\.?\\s*(\\d+(?:\\.\\d+)+)\\s*(?:-|−|–|—)\\s*(\\d+(?:\\.\\d+)+)(?![\\d.])", [i], T0, sr_dotted(Style), T1),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґA-Za-z])(ст|статті|ч|частини|пп|підпункти|п|пункти|абз|розд|гл|табл|рис)\\.?\\s*(\\d+)\\s*(?:-|−|–|—)\\s*(\\d+)(?!\\d)", [i], T1, sr_range(Style), Out).

sr_dotted(Style, M, R) :-
    m_cap(M, 1, A), m_cap(M, 3, X), m_cap(M, 4, Y), read_dotted(X, XW), read_dotted(Y, YW),
    (   Style == from_to -> cat([A, "від підпункту ", XW, " до підпункту ", YW], R)
    ;   cat([A, "підпункти ", XW, " ", YW], R)
    ).

sr_range(Style, M, R) :-
    m_cap(M, 2, K0), lower(K0, K), m_cap(M, 3, D1), m_cap(M, 4, D2),
    (   section_range(K, Compact, Gen, Form)
    ->  number_chars(L, D1), number_chars(H, D2), m_cap(M, 1, A),
        (   Style == from_to -> ow(L, Form, O1), ow(H, Form, O2), cat([A, "від ", O1, " до ", O2, " ", Gen], R)
        ;   nw(L, W1), nw(H, W2), cat([A, Compact, " ", W1, " ", W2], R)
        )
    ;   m_whole(M, R)
    ).

section_range("ст", "статті", "статті", gen_f).
section_range("статті", "статті", "статті", gen_f).
section_range("ч", "частини", "частини", gen_f).
section_range("частини", "частини", "частини", gen_f).
section_range("п", "пункти", "пункту", gen).
section_range("пункти", "пункти", "пункту", gen).
section_range("пп", "підпункти", "підпункту", gen).
section_range("підпункти", "підпункти", "підпункту", gen).
section_range("абз", "абзаци", "абзацу", gen).
section_range("розд", "розділи", "розділу", gen).
section_range("гл", "глави", "глави", gen_f).
section_range("табл", "таблиці", "таблиці", gen_f).
section_range("рис", "рисунки", "рисунка", gen).

%  "1.2.3" -> "один крапка два крапка три" (zero-padded parts digit by digit)
read_dotted(Num, Out) :-
    split_on(('.'), Num, Parts),
    maplist(dotted_part, Parts, Ws),
    join_with(" крапка ", Ws, Out).
dotted_part(P, W) :- ( P = ['0', _|_] -> dbd(P, W) ; nw_digits(P, W) ).
