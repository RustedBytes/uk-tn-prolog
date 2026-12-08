%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(identifiers, [ normalize_ip_addresses/2, normalize_coordinates/2, normalize_identifiers/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/readers').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/identifiers.rs: IP and MAC addresses, geographic
    coordinates, standards, UUIDs, hashes, ISBN/ISSN/VIN/SWIFT/IBAN,
    ЄДРПОУ, legal case numbers, passports, bank cards, licence plates. */

id_num(M, I, N) :- m_cap(M, I, D), digits_value(D, N).

hexdigit(C) :- ( digit(C) -> true ; memberchk(C, "abcdefABCDEF") ).

% ---------------------------------------------------------------------------
% IP / MAC
% ---------------------------------------------------------------------------

read_ipv6_group([], "порожня група") :- !.
read_ipv6_group(G, Out) :- rig(G, [], Parts), unwords(Parts, Out).
rig([], Ds, Parts) :- ( Ds == [] -> Parts = [] ; reverse(Ds, D), dbd(D, W), Parts = [W] ).
rig([C|Cs], Ds, Parts) :-
    (   digit(C) -> rig(Cs, [C|Ds], Parts)
    ;   ( Ds == [] -> Parts = P1 ; reverse(Ds, D), dbd(D, W), Parts = [W|P1] ),
        upper_char(C, U), spell_identifier_letters([U], L), P1 = [L|P2], rig(Cs, [], P2)
    ).

count_sub(T, S, N) :- findall(x, (append(_, R, T), append(S, _, R)), L), length(L, N).

valid_ipv6(V) :-
    count_sub(V, "::", NC), NC =< 1,
    split_on((':'), V, Gs0), exclude(==([]), Gs0, Gs),
    forall(member(G, Gs), (length(G, L), L =< 4, forall(member(C, G), hexdigit(C)))),
    length(Gs, N), ( NC =:= 1 -> N < 8 ; N =:= 8 ).

read_ipv6_address(V, Out) :-
    valid_ipv6(V), ipv6_groups(V, Gs), join_with(" двокрапка ", Gs, J), append("ай пі версії шість ", J, Out).
ipv6_groups([], []).
ipv6_groups([(':'), (':')|R], ["скорочення нулів"|Gs]) :- !, ipv6_groups(R, Gs).
ipv6_groups([(':')|R], Gs) :- !, ipv6_groups(R, Gs).
ipv6_groups(V, [W|Gs]) :- take_group(V, G, R), read_ipv6_group(G, W), ipv6_groups(R, Gs).
take_group([C|Cs], [C|G], R) :- C \== (':'), !, take_group(Cs, G, R).
take_group(R, [], R).

preceded_by_version_label(Prefix) :-
    reverse(Prefix, R0), pv_drop(R0, R1), pv_take(R1, RW), reverse(RW, W), lower(W, L),
    memberchk(L, ["версія", "версії", "version", "ver", "v"]).
pv_drop([C|Cs], R) :- char_code(C, X), X =< 32, !, pv_drop(Cs, R).
pv_drop(Cs, Cs).
pv_take([C|Cs], [C|W]) :- char_code(C, X), X > 32, \+ memberchk(C, "([:="), !, pv_take(Cs, W).
pv_take(_, []).

normalize_ip_addresses(T0, Out) :-
    re_sub("(^|[^0-9A-Fa-f])([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})\\.([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})\\.([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})(?![0-9A-Fa-f])", T0, id_mac, T1),
    re_sub("(^|[^0-9A-Fa-f])([0-9A-Fa-f]{2})[:-]([0-9A-Fa-f]{2})[:-]([0-9A-Fa-f]{2})[:-]([0-9A-Fa-f]{2})[:-]([0-9A-Fa-f]{2})[:-]([0-9A-Fa-f]{2})(?![0-9A-Fa-f])", T1, id_mac, T2),
    re_sub("(^|[^\\d.])(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})(?:/(\\d{1,3}))?(?::(\\d{1,5}))?(?![\\d:/]|\\.\\d)", T2, id_ipv4, T3),
    re_sub("(^|[^0-9A-Fa-f:])\\[([0-9A-Fa-f:]+)\\]:(\\d{1,5})(?!\\d)", T3, id_ipv6_port, T4),
    re_sub("(^|[^0-9A-Fa-f:])\\[([0-9A-Fa-f:]+)\\](?!:)", T4, id_ipv6_bracket, T5),
    re_sub("(^|[^0-9A-Fa-f:])((?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4})(?:/(\\d{1,3}))?(?![0-9A-Fa-f:/])", T5, id_ipv6, Out).

id_mac(M, R) :-
    findall(W, (between(2, 7, I), m_cap(M, I, G), read_ipv6_group(G, W)), Ws),
    join_with(" двокрапка ", Ws, J), m_cap(M, 1, A), cat([A, "мак адреса ", J], R).

id_ipv4(M, R) :-
    m_prefix(M, P),
    (   \+ preceded_by_version_label(P),
        findall(W, (between(2, 5, I), id_num(M, I, O), O =< 255, nw(O, W)), Ws), length(Ws, 4),
        ( m_matched(M, 6) -> id_num(M, 6, PL), PL =< 32, nw(PL, PLW), append(" префікс ", PLW, PS) ; PS = [] ),
        ( m_matched(M, 7) -> id_num(M, 7, Po), Po =< 65535, nw(Po, PoW), append(" порт ", PoW, POS) ; POS = [] )
    ->  unwords(["ай пі"|Ws], Addr), m_cap(M, 1, A), cat([A, Addr, PS, POS], R)
    ;   m_whole(M, R)
    ).

id_ipv6_port(M, R) :-
    m_cap(M, 2, V), id_num(M, 3, Po),
    (   read_ipv6_address(V, A6), Po =< 65535 -> nw(Po, PW), m_cap(M, 1, A), cat([A, A6, " порт ", PW], R)
    ;   m_whole(M, R)
    ).
id_ipv6_bracket(M, R) :-
    m_cap(M, 2, V), ( read_ipv6_address(V, A6) -> m_cap(M, 1, A), append(A, A6, R) ; m_whole(M, R) ).
id_ipv6(M, R) :-
    m_cap(M, 2, V),
    (   ( member(C, V), hexdigit(C), \+ digit(C) -> true ; contains(V, "::") ),
        read_ipv6_address(V, A6),
        ( m_matched(M, 3) -> id_num(M, 3, PL), PL =< 128, nw(PL, PLW), append(" префікс ", PLW, PS) ; PS = [] )
    ->  m_cap(M, 1, A), cat([A, A6, PS], R)
    ;   m_whole(M, R)
    ).

% ---------------------------------------------------------------------------
% Coordinates
% ---------------------------------------------------------------------------

coord_mag(['−'|T], T) :- !.
coord_mag([('+')|T], T) :- !.
coord_mag([('-')|T], T) :- !.
coord_mag(T, T).

decimal_coordinate(T, Out) :-
    coord_mag(T, Mg),
    ( split_decimal(Mg, I, F) -> decimal_words_or_digits(I, F, Out) ; digits_value(Mg, V), nw(V, Out) ).

exceeds_limit(T, Limit) :-
    coord_mag(T, Mg),
    ( split_decimal(Mg, I, F) -> true ; I = Mg, F = [] ),
    ( I == [] -> D = 0 ; digits_value(I, D) ),
    (   D > Limit -> true
    ;   D =:= Limit, member(C, F), C \== '0' -> true
    ).

negative_coord(T) :- ( T = ['−'|R] ; T = [('-')|R] ), !, member(C, R), C @>= '1', C @=< '9', !.

signed_quantity(T, Out) :-
    ( ( T = [('-')|_] ; T = ['−'|_] ) -> S = "мінус " ; T = [('+')|_] -> S = "плюс " ; S = [] ),
    decimal_coordinate(T, W), append(S, W, Out).

hemisphere(M0, Out) :-
    lower(M0, L0), exclude(==(' '), L0, L),
    (   L == "n" -> Out = "північної широти"
    ;   L == "s" -> Out = "південної широти"
    ;   L == "e" -> Out = "східної довготи"
    ;   L == "w" -> Out = "західної довготи"
    ;   ( starts_with(L, "пн") ; contains(L, "північ") ) -> Out = "північної широти"
    ;   ( starts_with(L, "пд") ; contains(L, "півден") ) -> Out = "південної широти"
    ;   ( starts_with(L, "сх") ; contains(L, "схід") ) -> Out = "східної довготи"
    ;   ( starts_with(L, "зх") ; contains(L, "зах") ) -> Out = "західної довготи"
    ;   Out = L
    ).

is_latitude_marker(L) :-
    ( L == "n" ; L == "s" ; starts_with(L, "пн") ; starts_with(L, "пд") ; contains(L, "широт") ), !.

normalize_coordinates(T0, Out) :-
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])((?:geo|координати)\\s*[:=]\\s*)((?:[+\\-]|−)?\\d{1,2}(?:\\.\\d+)?)\\s*[,;]\\s*((?:[+\\-]|−)?\\d{1,3}(?:\\.\\d+)?)(?:\\s*[,;]\\s*((?:[+\\-]|−)?\\d+(?:\\.\\d+)?))?", [i], T0, co_geo, T1),
    re_sub_flags("(^|[^A-Za-z])(?:lat(?:itude)?|широта)\\s*[:=]\\s*((?:[+\\-]|−)?\\d{1,2}(?:[.,]\\d+)?)\\s*[,; ]+\\s*(?:lon(?:gitude)?|довгота)\\s*[:=]\\s*((?:[+\\-]|−)?\\d{1,3}(?:[.,]\\d+)?)", [i], T1, co_labelled, T2),
    re_sub_flags("(^|[\\s(\\[{:,;])((?:Від|від|До|до))\\s+(\\d{1,3})\\s*°\\s*([NSEW])(?:\\s+(?:широти|довготи))?(?![A-Za-zА-Яа-яЄєІіЇїҐґ])", [i], T2, co_gov_marker, T3),
    re_sub_flags("(^|[\\s(\\[{:,;])((?:Від|від|До|до))\\s+(\\d{1,3})\\s*°\\s*(широти|довготи)(?![А-Яа-яЄєІіЇїҐґ])", [i], T3, co_gov_axis, T4),
    re_sub_flags("(^|[^\\d])(\\d{1,3})\\s*°\\s*(\\d{1,2})[.,](\\d+)\\s*(?:′|')\\s*((?:N|S|E|W)|(?:пн|пд|сх|зх)\\.?\\s*(?:ш|д)\\.?)", [i], T4, co_dec_minutes, T5),
    re_sub_flags("(^|[^\\d.,])((?:[+\\-])?)(\\d{1,3})(?:(?:[.,](\\d+)\\s*(?:°)?)|(?:°\\s*))\\s*([NSEW])(?:\\s+(?:широт[а-яіїєґ]*|довгот[а-яіїєґ]*))?(?![A-Za-zА-Яа-яЄєІіЇїҐґ])", [i], T5, co_decimal, T6),
    re_sub_flags("(^|[^\\d])(\\d{1,3})\\s*°\\s*(\\d{1,2})\\s*(?:′|')\\s*(?:(\\d{1,2})\\s*(?:″|\")\\s*)?((?:N|S|E|W)|(?:пн|пд|сх|зх)\\.?\\s*(?:ш|д)\\.?|північн[а-яіїєґ]+\\s+широт[а-яіїєґ]+|південн[а-яіїєґ]+\\s+широт[а-яіїєґ]+|східн[а-яіїєґ]+\\s+довгот[а-яіїєґ]+|західн[а-яіїєґ]+\\s+довгот[а-яіїєґ]+)", [i], T6, co_dms, Out).

co_geo(M, R) :-
    m_cap(M, 3, La), m_cap(M, 4, Lo),
    (   \+ exceeds_limit(La, 90), \+ exceeds_limit(Lo, 180)
    ->  decimal_coordinate(La, LaW), decimal_coordinate(Lo, LoW),
        ( negative_coord(La) -> NS = "південної" ; NS = "північної" ),
        ( negative_coord(Lo) -> EW = "західної" ; EW = "східної" ),
        m_cap(M, 1, A),
        cat([A, "географічні координати: ", LaW, " градуса ", NS, " широти, ", LoW, " градуса ", EW, " довготи"], O1),
        ( m_matched(M, 5) -> m_cap(M, 5, H), signed_quantity(H, HW), cat([O1, ", висота ", HW, " метрів"], R) ; R = O1 )
    ;   m_whole(M, R)
    ).

co_labelled(M, R) :-
    m_cap(M, 2, La), m_cap(M, 3, Lo),
    (   \+ exceeds_limit(La, 90), \+ exceeds_limit(Lo, 180)
    ->  decimal_coordinate(La, LaW), decimal_coordinate(Lo, LoW),
        ( negative_coord(La) -> NS = " південна" ; NS = " північна" ),
        ( negative_coord(Lo) -> EW = " західна" ; EW = " східна" ),
        m_cap(M, 1, A), cat([A, "широта ", LaW, NS, ", довгота ", LoW, EW], R)
    ;   m_whole(M, R)
    ).

genitive_degrees(V, Out) :- nw_case(V, m, gen, W), ( V =:= 1 -> U = "градуса" ; U = "градусів" ), cat([W, " ", U], Out).

co_gov_marker(M, R) :-
    m_cap(M, 4, Mk), lower(Mk, L), id_num(M, 3, D), ( ( L == "n" ; L == "s" ) -> Lim = 90 ; Lim = 180 ),
    (   D =< Lim -> m_cap(M, 1, A), m_cap(M, 2, P), genitive_degrees(D, GD), hemisphere(Mk, H), cat([A, P, " ", GD, " ", H], R)
    ;   m_whole(M, R)
    ).
co_gov_axis(M, R) :-
    m_cap(M, 4, Ax), lower(Ax, L), id_num(M, 3, D), ( starts_with(L, "широт") -> Lim = 90 ; Lim = 180 ),
    (   D =< Lim -> m_cap(M, 1, A), m_cap(M, 2, P), genitive_degrees(D, GD), cat([A, P, " ", GD, " ", Ax], R)
    ;   m_whole(M, R)
    ).

co_dec_minutes(M, R) :-
    id_num(M, 2, D), id_num(M, 3, Mi), m_cap(M, 4, F), m_cap(M, 5, Mk), lower(Mk, L),
    ( ( L == "n" ; L == "s" ; starts_with(L, "пн") ; starts_with(L, "пд") ) -> Lim = 90 ; Lim = 180 ),
    ( member(C, F), C \== '0' -> NZ = true ; NZ = false ),
    (   ( D > Lim ; Mi > 59 ; D =:= Lim, ( Mi =\= 0 ; NZ == true ) ) -> m_whole(M, R)
    ;   m_cap(M, 3, MiT), decimal_words(MiT, F, FW)
    ->  nw(D, DW), plural_form(D, "градус", "градуси", "градусів", DF), hemisphere(Mk, H), m_cap(M, 1, A),
        cat([A, DW, " ", DF, " ", FW, " хвилини ", H], R)
    ;   m_whole(M, R)
    ).

co_decimal(M, R) :-
    id_num(M, 3, D), m_cap(M, 5, Mk), lower(Mk, L),
    ( is_latitude_marker(L) -> Lim = 90 ; Lim = 180 ),
    ( m_matched(M, 4), m_cap(M, 4, F), member(C, F), C \== '0' -> NZ = true ; NZ = false ),
    (   ( D > Lim ; D =:= Lim, NZ == true ) -> m_whole(M, R)
    ;   (   m_matched(M, 4) -> m_cap(M, 3, DT), m_cap(M, 4, F2), decimal_words_or_digits(DT, F2, V), U = "градуса"
        ;   nw(D, V), plural_form(D, "градус", "градуси", "градусів", U)
        ),
        hemisphere(Mk, H), m_cap(M, 1, A), cat([A, V, " ", U, " ", H], R)
    ).

co_dms(M, R) :-
    id_num(M, 2, D), m_cap(M, 5, Mk), lower(Mk, L),
    ( is_latitude_marker(L) -> Lim = 90 ; Lim = 180 ),
    (   ( D > Lim ; m_matched(M, 3), id_num(M, 3, X), X > 59 ; m_matched(M, 4), id_num(M, 4, Y), Y > 59 ) -> m_whole(M, R)
    ;   nw(D, DW), plural_form(D, "градус", "градуси", "градусів", DF),
        ( m_matched(M, 3) -> id_num(M, 3, Mi), nw_g(Mi, f, MiW), plural_form(Mi, "хвилина", "хвилини", "хвилин", MF), MP = [MiW, MF] ; MP = [] ),
        ( m_matched(M, 4) -> id_num(M, 4, S), nw_g(S, f, SW), plural_form(S, "секунда", "секунди", "секунд", SF), SP = [SW, SF] ; SP = [] ),
        hemisphere(Mk, H), append([[DW, DF], MP, SP, [H]], Parts), unwords(Parts, J), m_cap(M, 1, A), append(A, J, R)
    ).

% ---------------------------------------------------------------------------
% Identifiers
% ---------------------------------------------------------------------------

read_code_characters(V, Out) :-
    findall(W, ( member(C, V), ( digit(C) -> dbd([C], W) ; ( latin(C) ; uk_letter(C) ; C == '’' ) -> spell_identifier_letters([C], W) ) ), Ws),
    unwords(Ws, Out).

read_standard_body(B, Out) :- rsb(B, Parts), unwords(Parts, Out).
rsb([], []).
rsb([C|Cs], Parts) :-
    (   space_char(C) -> rsb(Cs, Parts)
    ;   digit(C) -> rsb_digits([C|Cs], Ds, R), ( Ds = ['0', _|_] -> dbd(Ds, W) ; nw_digits(Ds, W) ), Parts = [W|P1], rsb(R, P1)
    ;   C == ('.') -> Parts = ["крапка"|P1], rsb(Cs, P1)
    ;   memberchk(C, "-–—") -> Parts = ["дефіс"|P1], rsb(Cs, P1)
    ;   C == (':') -> Parts = ["двокрапка"|P1], rsb(Cs, P1)
    ;   C == ('/') -> Parts = ["слеш"|P1], rsb(Cs, P1)
    ;   ( latin(C) ; uk_letter(C) ) -> rsb_letters([C|Cs], Ls, R), spell_identifier_letters(Ls, W), Parts = [W|P1], rsb(R, P1)
    ;   rsb(Cs, Parts)
    ).
rsb_digits([C|Cs], [C|Ds], R) :- digit(C), !, rsb_digits(Cs, Ds, R).
rsb_digits(R, [], R).
rsb_letters([C|Cs], [C|Ls], R) :- ( latin(C) ; uk_letter(C) ), !, rsb_letters(Cs, Ls, R).
rsb_letters(R, [], R).

normalize_identifiers(T0, Out) :-
    Std = "(?:(?:ДСТУ|ТУ\\s+У)(?:\\s+(?:EN\\s+)?ISO)?|ДНАОП|ISO(?:\\s*/\\s*IEC)?|IEC|IEEE|ГОСТ|ДБН)",
    UL = "(?:А|Б|В|Г|Ґ|Д|Е|Є|Ж|З|И|І|Ї|Й|К|Л|М|Н|О|П|Р|С|Т|У|Ф|Х|Ц|Ч|Ш|Щ|Ю|Я)",
    append(["(?:[A-Za-z0-9]+|", UL, ")"], Atom),
    append(["(^|[\\s(\\[{:,;])(", Std, ")(\\s+|-|–|—)((?:(?:[A-Za-z]|", UL, ")\\.)?\\d+(?:(?:\\s*(?:\\.|:|/)\\s*|(?:-|–|—))", Atom, ")*)(?![A-Za-z0-9])"], P1),
    re_sub_flags(P1, [i], T0, id_standard, T1),
    re_sub_flags("(^|[^A-Za-z0-9.])(802\\.\\d{1,2}(?:[A-Za-z]{1,3})?(?:(?:-|–|—)\\d{4})?)(?![A-Za-z0-9]|\\.\\d)", [i], T1, id_ieee, T2),
    re_sub("\\b([0-9A-Fa-f]{8})-([0-9A-Fa-f]{4})-([0-9A-Fa-f]{4})-([0-9A-Fa-f]{4})-([0-9A-Fa-f]{12})\\b", T2, id_uuid, T3),
    re_sub_flags("\\bUUID\\s*[:=]?\\s*([0-9A-Fa-f]{32})\\b", [i], T3, id_compact_uuid, T4),
    re_sub_flags("\\b((?:SHA-?(?:1|224|256|384|512)|SHA3-?(?:256|512)|BLAKE2[bs]|MD5))\\s*[:=]?\\s*([0-9A-Fa-f]{16,128})\\b", [i], T4, id_hash, T5),
    re_sub_flags("\\b(ISBN(?:-1[03])?)\\s*[:№#]?\\s*((?:97[89][ -]?)?[0-9Xx](?:[ -]?[0-9Xx]){8,12})\\b", [i], T5, id_isbn, T6),
    re_sub_flags("\\b(ISSN(?:-L)?)\\s*[:№#]?\\s*(\\d{4})[ -]?(\\d{3}[\\dXx])\\b", [i], T6, id_issn, T7),
    re_sub_flags("\\b(VIN)\\s*[:№#]?\\s*([A-HJ-NPR-Z0-9]{17})\\b", [i], T7, id_vin, T8),
    re_sub_flags("\\b((?:SWIFT|BIC))\\s*[:№#]?\\s*([A-Z]{4}[A-Z]{2}[A-Z0-9]{2}(?:[A-Z0-9]{3})?)\\b", [i], T8, id_swift, T9),
    re_sub_flags("\\bUA\\s*(\\d{2})(?:\\s*(\\d{4})){6}\\s*(\\d{1})\\b", [i], T9, id_iban, T10),
    re_sub_flags("\\b([A-Z]{2})[ -]?(\\d{2})((?:[ -]?[A-Z0-9]){11,30})\\b", [i], T10, id_foreign_iban, T11),
    re_sub_flags("(ЄДРПОУ|ЄДР|код\\s+ЄДРПОУ)\\s*[:№#]?\\s*(\\d{8})\\b", [i], T11, id_edrpou, T12),
    re_sub_flags("(РНОКПП|ІПН|податковий\\s+номер)\\s*[:№#]?\\s*(\\d{10})\\b", [i], T12, id_lower_digits, T13),
    re_sub_flags("(індекс|поштовий\\s+індекс)\\s*[:№#]?\\s*(\\d{5})\\b", [i], T13, id_lower_digits, T14),
    re_sub("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])((?:справа|Справа|справі|Справі|справу|Справу|провадження|Провадження|закон|Закон|закону|Закону|наказ|Наказ|постанова|Постанова|розпорядження|Розпорядження|рішення|Рішення|ухвала|Ухвала|договір|Договір|контракт|Контракт|рахунок|Рахунок|замовлення|Замовлення|акт|Акт|лист|Лист)(?:\\s+[^№\\s]+)?\\s*)№\\s*([^\\s,.;:!?()]+)", T14, id_legal, T15),
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])(ЄРДР\\.?\\s*)№?\\s*(\\d{8,20})(?!\\d)", [i], T15, id_erdr, T16),
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])(паспорт\\s+)([^\\s\\d]+)\\s*(\\d{6,9})(?!\\d)", [i], T16, id_passport, T17),
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])((?:картка|картку|карта|карту)\\s+)(\\d{4})[\\s-]+(?:\\*{4}|xxxx|XXXX)[\\s-]+(?:\\*{4}|xxxx|XXXX)[\\s-]+(\\d{4})(?!\\d)", [i], T17, id_masked_card, T18),
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])((?:картка|картку|карта|карту)\\s+)(\\d{4})[\\s-]+(\\d{4})[\\s-]+(\\d{4})[\\s-]+(\\d{4})(?!\\d)", [i], T18, id_full_card, T19),
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])((?:номер\\s+картки|картка|картку|картки|карта|карту)\\s+)(\\d(?:[ -]?\\d){11,18})(?!\\d)", [i], T19, id_var_card, T20),
    re_sub("(^|[\\s,.;:!?()])((?:А|В|Е|І|К|М|Н|О|Р|С|Т|Х){2})\\s*(\\d{4})\\s*((?:А|В|Е|І|К|М|Н|О|Р|С|Т|Х){2})(?![А-Яа-яЄєІіЇїҐґ])", T20, id_plate, Out).

id_standard(M, R) :-
    m_cap(M, 2, L0), re_sub("\\s*/\\s*", L0, id_slash, L), m_cap(M, 3, D),
    ( trim(D, []) -> SD = " " ; SD = " дефіс " ),
    m_cap(M, 4, B), read_standard_body(B, BW), m_cap(M, 1, A), cat([A, L, SD, BW], R).
id_slash(_, " слеш ").
id_ieee(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), read_standard_body(B, W), append(A, W, R).
id_uuid(M, R) :- findall(W, (between(1, 5, I), m_cap(M, I, G), read_code_characters(G, W)), Ws), join_with(" дефіс ", Ws, J), append("ю у ай ді ", J, R).
id_compact_uuid(M, R) :-
    m_cap(M, 1, V), length(A, 8), length(B, 4), length(C, 4), length(D, 4), append([A, B, C, D, E], V),
    maplist(read_code_characters, [A, B, C, D, E], Ws), join_with(" дефіс ", Ws, J), append("ю у ай ді ", J, R).
id_hash(M, R) :- m_cap(M, 1, L), m_cap(M, 2, H), spell_identifier_letters(L, LW), read_code_characters(H, HW), cat([LW, " хеш ", HW], R).
id_isbn(M, R) :- m_cap(M, 2, V), include(id_alnum, V, V1), read_code_characters(V1, W), append("ай ес бі ен ", W, R).
id_alnum(C) :- ( digit(C) ; latin(C) ), !.
id_issn(M, R) :-
    m_cap(M, 1, L), lower(L, LL), ( contains(LL, "-l") -> Lab = "ай ес ес ен ел " ; Lab = "ай ес ес ен " ),
    m_cap(M, 2, A), m_cap(M, 3, B), dbd(A, AW), read_code_characters(B, BW), cat([Lab, AW, " ", BW], R).
id_vin(M, R) :- m_cap(M, 2, V), read_code_characters(V, W), append("він номер ", W, R).
id_swift(M, R) :- m_cap(M, 2, V), read_code_characters(V, W), append("свіфт код ", W, R).
id_iban(M, R) :-
    m_whole(M, W), include(digit, W, Ds), length(Ds, L),
    ( L =:= 27 -> spell_identifier_letters("UA", UA), dbd(Ds, DW), cat(["айбан ", UA, " ", DW], R) ; R = W ).
id_foreign_iban(M, R) :-
    m_cap(M, 1, C), m_cap(M, 2, D), m_cap(M, 3, Rest), include(id_alnum, Rest, R1),
    spell_identifier_letters(C, CW), dbd(D, DW), read_code_characters(R1, RW), cat(["айбан ", CW, " ", DW, " ", RW], R).
id_edrpou(M, R) :- m_cap(M, 2, D), dbd(D, DW), append("єдиний державний реєстр підприємств та організацій України ", DW, R).
id_lower_digits(M, R) :- m_cap(M, 1, L), lower(L, LL), m_cap(M, 2, D), dbd(D, DW), cat([LL, " ", DW], R).
id_legal(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, V), read_structured_identifier(V, W), cat([A, B, "номер ", W], R).
id_erdr(M, R) :- m_cap(M, 1, A), m_cap(M, 3, D), dbd(D, DW), cat([A, "єдиний реєстр досудових розслідувань номер ", DW], R).
id_passport(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), m_cap(M, 3, L), m_cap(M, 4, D), spell_identifier_letters(L, LW), dbd(D, DW), cat([A, P, LW, " ", DW], R).
id_masked_card(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), m_cap(M, 3, X), m_cap(M, 4, Y), dbd(X, XW), dbd(Y, YW), cat([A, P, XW, " зірочки зірочки ", YW], R).
id_full_card(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), findall(W, (between(3, 6, I), m_cap(M, I, G), dbd(G, W)), Ws), unwords(Ws, J), cat([A, P, J], R).
id_var_card(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), m_cap(M, 3, V), include(digit, V, Ds), dbd(Ds, W), cat([A, P, W], R).
id_plate(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, L1), m_cap(M, 3, D), m_cap(M, 4, L2),
    spell_identifier_letters(L1, W1), dbd(D, DW), spell_identifier_letters(L2, W2), cat([A, "номерний знак ", W1, " ", DW, " ", W2], R).
