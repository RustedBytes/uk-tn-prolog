%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(structural, [ normalize_unicode/3, normalize_typography/2, normalize_homoglyphs/2,
                        normalize_web/2, spell_web/2, normalize_addresses/2,
                        normalize_number_groups/3, normalize_sections/2, normalize_symbols/2,
                        normalize_phones/3, read_phone/3, is_uk/1, is_uk_letter/1,
                        is_word_alnum/1, is_word_joiner/1, roman_value/2, roman_valid/1,
                        drop_ws/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/numbers').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/structural.rs: Unicode cleanup, typography, homoglyphs,
    web addresses, postal addresses, digit grouping, section references,
    symbols and phone numbers. */

is_uk(C) :-
    char_code(C, X),
    (   X >= 0x430, X =< 0x44F -> true
    ;   X >= 0x410, X =< 0x42F -> true
    ;   memberchk(X, [0x454, 0x404, 0x456, 0x406, 0x457, 0x407, 0x491, 0x490, 0x2019, 0x27])
    ).
is_word_joiner(C) :- memberchk(C, ['\'', '’', '–', ('-')]).
is_uk_letter(C) :- is_uk(C), \+ is_word_joiner(C).
is_word_alnum(C) :- ( is_uk_letter(C) -> true ; latin(C) -> true ; digit(C) ).

% ---------------------------------------------------------------------------
% normalize_unicode(+QuoteStyle, +In, -Out)
% ---------------------------------------------------------------------------

normalize_unicode(QS, In, Out) :- nu(In, ' ', QS, [], Out).

%  nu(Rest, Prev, QuoteStyle, OutSoFarReversed, Out)
nu([], _, _, Acc, Out) :- reverse(Acc, Out).
nu([C|Cs], Prev, QS, Acc, Out) :-
    ( Cs = [Next|_] -> true ; Next = ' ' ),
    (   Next == '\x306\', ( C == 'и' ; C == 'И' )
    ->  ( C == 'и' -> R = 'й' ; R = 'Й' ), Cs = [_|Cs1], nu(Cs1, Next, QS, [R|Acc], Out)
    ;   Next == '\x308\', ( C == 'і' ; C == 'І' )
    ->  ( C == 'і' -> R = 'ї' ; R = 'Ї' ), Cs = [_|Cs1], nu(Cs1, Next, QS, [R|Acc], Out)
    ;   apostrophe_variant(C), inside_word(C, Prev, Next)
    ->  nu(Cs, C, QS, ['\''|Acc], Out)
    ;   C == '−', power_of_ten(Acc, Prev, Next)
    ->  nu(Cs, C, QS, [C|Acc], Out)
    ;   ( C == '−' ; C == '－' ) -> nu(Cs, C, QS, [('-')|Acc], Out)
    ;   C == '＋' -> nu(Cs, C, QS, [('+')|Acc], Out)
    ;   memberchk(C, ['‐', '‑', '‒']) -> nu(Cs, C, QS, ['–'|Acc], Out)
    ;   is_quote(C), QS \== keep
    ->  quote_out(QS, C, Prev, Next, Acc, Acc1), nu(Cs, C, QS, Acc1, Out)
    ;   nu(Cs, C, QS, [C|Acc], Out)
    ).

is_quote(C) :- memberchk(C, ['«', '»', '„', '“', '”', '‟', '‹', '›', '"']).
is_opening_quote(C) :- memberchk(C, ['«', '„', '‟', '‹']).
apostrophe_variant(C) :- memberchk(C, ['ʼ', '´', '′', '‛', '‘']).

inside_word('′', Prev, Next) :- !,
    ( is_uk_letter(Prev) ; latin(Prev) ), !, ( is_uk_letter(Next) ; latin(Next) ), !.
inside_word(_, Prev, Next) :- is_word_alnum(Prev), is_word_alnum(Next).

%  "10−n": the minus right after "10" stays for the scientific pass.
power_of_ten(Acc, '0', Next) :- digit(Next), Acc = ['0', '1'|T], ( T = [D|_] -> \+ digit(D) ; true ).

quote_out(straight, _, _, _, Acc, ['"'|Acc]).
quote_out(guillemets, C, _, _, Acc, [Q|Acc]) :- ( ( is_opening_quote(C) ; C == '“' ) -> Q = '«' ; Q = '»' ).
quote_out(strip, _, Prev, Next, Acc, Acc1) :-
    (   is_word_alnum(Prev), is_word_alnum(Next), Acc \= [' '|_] -> Acc1 = [' '|Acc] ; Acc1 = Acc ).

% ---------------------------------------------------------------------------
% normalize_typography
% ---------------------------------------------------------------------------

normalize_typography(In, Out) :-
    maplist(nbsp_space, In, T1),
    strip_pair(T1, ('*'), T2),
    strip_pair(T2, '_', T3),
    exclude(==('`'), T3, T4),
    maplist(rq, T4, T5),
    re_sub("[ \\t]+(\\.(?=\\d|[.,;:!?]|$)|[,;:!?])", T5, cap1_only, T6),
    re_sub("(км|м|см³|см3|кбіт|Кбіт|мбіт|Мбіт|гбіт|Гбіт)[ \\t]*/[ \\t]*(год|с(?:²|2)?|c(?:²|2)?)(?![A-Za-z])",
           T6, unit_slash, T7),
    re_sub("([A-Za-z])[ \\t]*/[ \\t]*([A-Za-z])", T7, ascii_slash, T8),
    re_sub("(\\d)\\s+(?:х|Х)\\s+(\\d)", T8, cyr_dim, Out).

nbsp_space(C, S) :- ( memberchk(C, ['\xa0\', '\x2009\', '\x202f\', '\x2060\']) -> S = ' ' ; S = C ).
rq(C, R) :- ( C == '’' -> R = '\'' ; R = C ).

cap1_only(M, R) :- m_cap(M, 1, R).
unit_slash(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, D0),
    ( D0 = ['c'|T] -> D = ['с'|T] ; D = D0 ),
    append(A, [('/')|D], R).
ascii_slash(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), append(A, [('/')|B], R).
cyr_dim(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), append(A, " × ", T), append(T, B, R).

%  Removes runs of exactly two marker characters (Markdown emphasis).
strip_pair([], _, []).
strip_pair([C|Cs], M, Out) :-
    (   C == M
    ->  run(Cs, M, 1, N, Rest),
        ( N =:= 2 -> Out = Out1 ; length(Run, N), maplist(=(M), Run), append(Run, Out1, Out) ),
        strip_pair(Rest, M, Out1)
    ;   Out = [C|Out1], strip_pair(Cs, M, Out1)
    ).
run([C|Cs], M, N0, N, R) :- C == M, !, N1 is N0 + 1, run(Cs, M, N1, N, R).
run(Cs, _, N, N, Cs).

% ---------------------------------------------------------------------------
% Homoglyphs: words mixing Latin and Cyrillic lookalikes
% ---------------------------------------------------------------------------

normalize_homoglyphs(In, Out) :- hg(In, Out).

hg([], []).
hg(Cs, Out) :-
    Cs = [C|_], uncertain_char(C), !,
    take_uncertain(Cs, W, Rest),
    repair_word(W, W1),
    append(W1, Out1, Out),
    hg(Rest, Out1).
hg([C|Cs], [C|Out]) :- hg(Cs, Out).

uncertain_char(C) :- ( latin(C) -> true ; is_uk(C) -> true ; is_word_joiner(C) ).
take_uncertain([C|Cs], [C|W], R) :- uncertain_char(C), !, take_uncertain(Cs, W, R).
take_uncertain(Cs, [], Cs).

repair_word(W, Out) :-
    include(latin, W, Ls), length(Ls, NL),
    include(is_uk_letter, W, Us), length(Us, NU),
    (   NL > 0, NU > 0
    ->  ( NU >= NL -> Dir = to_cyr ; Dir = to_lat ),
        ( maplist(repair_char(Dir), W, W1) -> Out = W1 ; Out = W )
    ;   Out = W
    ).

repair_char(to_cyr, C, R) :- ( latin(C) -> lat_cyr(C, R) ; R = C ).
repair_char(to_lat, C, R) :- ( is_uk_letter(C) -> lat_cyr(R, C) ; R = C ).

lat_cyr(a, 'а'). lat_cyr(e, 'е'). lat_cyr(i, 'і'). lat_cyr(o, 'о'). lat_cyr(p, 'р').
lat_cyr(c, 'с'). lat_cyr(x, 'х'). lat_cyr(y, 'у'). lat_cyr('A', 'А'). lat_cyr('B', 'В').
lat_cyr('C', 'С'). lat_cyr('E', 'Е'). lat_cyr('H', 'Н'). lat_cyr('I', 'І'). lat_cyr('K', 'К').
lat_cyr('M', 'М'). lat_cyr('O', 'О'). lat_cyr('P', 'Р'). lat_cyr('T', 'Т'). lat_cyr('X', 'Х').

% ---------------------------------------------------------------------------
% Web: DOIs, emails, URLs, .ua domains, hashtags, handles
% ---------------------------------------------------------------------------

spell_web(V0, Out) :-
    strip_trailing(V0, ".,!?", V1),
    re_sub_flags("\\.(ua|укр)(?=$|[/?#])", [i], V1, ua_label, V2),
    foldl(web_symbol, [ "@"-" равлик ", "."-" крапка ", "/"-" слеш ", ":"-" двокрапка ",
                        "-"-" дефіс ", "_"-" підкреслення ", "?"-" знак питання ",
                        "="-" дорівнює ", "&"-" амперсанд ", "#"-" решітка ", "+"-" плюс " ],
          V2, V3),
    trim_spaces(V3, Out).

web_symbol([S]-W, In, Out) :- sym_replace(In, S, W, Out).
sym_replace([], _, _, []).
sym_replace([C|Cs], S, W, Out) :-
    ( C == S -> append(W, Out1, Out) ; Out = [C|Out1] ), sym_replace(Cs, S, W, Out1).

strip_trailing(V, Set, Out) :-
    reverse(V, R), drop_set(R, Set, R1), reverse(R1, Out).
drop_set([C|Cs], Set, R) :- memberchk(C, Set), !, drop_set(Cs, Set, R).
drop_set(Cs, _, Cs).

ua_label(M, R) :- m_cap(M, 1, L), lower(L, LL), ( LL == "ua" -> R = " крапка ю ей " ; R = " крапка укр " ).

normalize_web(T0, Out) :-
    re_sub_flags("\\bdoi\\s*:\\s*(10\\.\\d{4,9}/[-._;()/:A-Za-z0-9]*[A-Za-z0-9])", [i], T0, doi, T1),
    re_sub("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ0-9._%+\\-])([A-Za-zА-Яа-яЄєІіЇїҐґ0-9._%+\\-]+@[A-Za-zА-Яа-яЄєІіЇїҐґ0-9\\-]+(?:\\.[A-Za-zА-Яа-яЄєІіЇїҐґ0-9\\-]+)+)",
           T1, email, T2),
    re_sub_flags("\\b(?:(?:https?|ftp)://|www\\.)\\S+|\\b(?:[A-Za-zА-Яа-яЄєІіЇїҐґ0-9-]+\\.)+[A-Za-zА-Яа-яЄєІіЇїҐґ]{2,63}(?:[/?#]\\S*)?",
                 [i], T2, url, T3),
    re_sub_flags("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ0-9])\\.(ua|укр)(?![A-Za-zА-Яа-яЄєІіЇїҐґ0-9])", [i], T3, standalone_domain, T4),
    re_sub("#([A-Za-zА-Яа-яЄєІіЇїҐґ0-9_]+)", T4, hashtag, T5),
    re_sub("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ0-9._%+-])@([A-Za-z][A-Za-z0-9_]{1,30})", T5, handle, Out).

doi(M, R) :- m_cap(M, 1, D), spell_web(D, S), append("ді оу ай ", S, R).
email(M, R) :- m_cap(M, 1, A), m_cap(M, 2, E), spell_web(E, S), append(A, S, R).
url(M, R) :- m_whole(M, U), spell_web(U, R).
standalone_domain(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, L), lower(L, LL),
    ( LL == "ua" -> W = "крапка ю ей" ; W = "крапка укр" ), append(A, W, R).
hashtag(M, R) :- m_cap(M, 1, T), append("хештег ", T, R).
handle(M, R) :- m_cap(M, 1, A), m_cap(M, 2, H), append(A, "акаунт ", T), append(T, H, R).

% ---------------------------------------------------------------------------
% Postal addresses
% ---------------------------------------------------------------------------

normalize_addresses(T, Out) :-
    re_sub_flags("((?:смт|просп|пров|корп|буд|вул|наб|бул|оф|кв|обл|під|пов|р-н|пр|пл|м|с|б(?!\\.п)))\\.(?=\\s*[A-Za-zА-Яа-яЄєІіЇїҐґ0-9])",
                 [i], T, address_word, Out).

address_word(M, R) :-
    m_whole(M, Whole), m_cap(M, 1, K0), lower(K0, Key), m_before(M, Before), m_suffix(M, After),
    (   Before = [P|_], ( is_uk_letter(P) ; latin(P) ; digit(P) ; P == ('/') )
    ->  R = Whole
    ;   memberchk(Key, ["м", "с", "корп"]), drop_ws(After, A1), \+ ( A1 = [F|_], ( upper_uk(F) ; latin_upper(F) ; digit(F) ) )
    ->  R = Whole
    ;   Key == "м", locative_before(Before) -> R = "місті"
    ;   Key == "м", genitive_before(Before) -> R = "міста"
    ;   Key == "м", drop_ws(After, A2), append("Києва", Rest, A2), \+ ( Rest = [X|_], is_uk_letter(X) )
    ->  R = "міста"
    ;   Key == "с", reverse(Before, BF), lower(BF, BL), append(_, "вакуумі ", BL)
    ->  R = Whole
    ;   address_abbr(Key, W) -> R = W
    ;   R = Whole
    ).

drop_ws([C|Cs], R) :- space_char(C), !, drop_ws(Cs, R).
drop_ws(Cs, Cs).

%  The text before ends with "у " / "в " (or "від ", "до ", ...).
locative_before(B) :- reverse(B, T), lower(T, L), re_test("(^|[\\s(])(?:у|в)\\s+$", L).
genitive_before(B) :- reverse(B, T), lower(T, L), re_test("(^|[\\s(])(?:від|до|з|із|зі|для)\\s+$", L).

address_abbr("м", "місто").       address_abbr("с", "село").
address_abbr("смт", "селище міського типу"). address_abbr("вул", "вулиця").
address_abbr("просп", "проспект"). address_abbr("пр", "проспект").
address_abbr("пров", "провулок"). address_abbr("пл", "площа").
address_abbr("бул", "бульвар").   address_abbr("наб", "набережна").
address_abbr("буд", "будинок").   address_abbr("б", "будинок").
address_abbr("кв", "квартира").   address_abbr("оф", "офіс").
address_abbr("корп", "корпус").   address_abbr("під", "під'їзд").
address_abbr("пов", "поверх").    address_abbr("обл", "область").
address_abbr("р-н", "район").

% ---------------------------------------------------------------------------
% Digit groups
% ---------------------------------------------------------------------------

normalize_number_groups(Parse, T0, Out) :-
    re_sub("(^|[\\s(\\[{=:;])([+\\-]?)([.,])(\\d+)(?![\\d.,])", T0, leading_decimal, T1),
    re_sub("\\b\\d{1,3}(?: \\d{3})+\\b", T1, drop_spaces, T2),
    (   Parse == true
    ->  re_sub("(^|[^\\d.,])(\\d{1,3}(?:,\\d{3}){2,})(?!\\d)", T2, drop_commas, T3),
        re_sub("(^|[^\\d.,])(\\d{1,3}(?:\\.\\d{3}){2})(?!\\.?\\d)", T3, drop_dots, Out)
    ;   Out = T2
    ).

leading_decimal(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, S), m_cap(M, 3, P), m_cap(M, 4, D),
    cat([A, S, "0", P, D], R).
drop_spaces(M, R) :- m_whole(M, W), exclude(==(' '), W, R).
drop_commas(M, R) :- m_cap(M, 1, A), m_cap(M, 2, N), exclude(==(','), N, N1), append(A, N1, R).
drop_dots(M, R) :- m_cap(M, 1, A), m_cap(M, 2, N), exclude(==('.'), N, N1), append(A, N1, R).

% ---------------------------------------------------------------------------
% Section references: ст. 19, ч. 2, п. 3, розд. II
% ---------------------------------------------------------------------------

normalize_sections(T, Out) :-
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґA-Za-z])(ст|ч|пп|п|абз|розд|гл|табл|рис)\\.\\s*(?=\\d|[MDCLXVI])",
                 [i], T, section, Out).

section(M, R) :-
    m_whole(M, W), m_cap(M, 1, A), m_cap(M, 2, K0), lower(K0, K), m_prefix(M, Prefix),
    (   K == "ст", trailing_roman(Prefix) -> R = W
    ;   section_word(K, Word) -> cat([A, Word, " "], R)
    ;   R = W
    ).

trailing_roman(Prefix) :-
    re_test("([MDCLXVI]{1,6})\\s*$", Prefix),
    reverse(Prefix, RP), drop_ws(RP, RP1), take_roman(RP1, RR), reverse(RR, Roman),
    roman_valid(Roman).
take_roman([C|Cs], [C|R]) :- memberchk(C, "MDCLXVI"), !, take_roman(Cs, R).
take_roman(_, []).

section_word("ст", "стаття").  section_word("ч", "частина").  section_word("пп", "підпункт").
section_word("п", "пункт").    section_word("абз", "абзац").  section_word("розд", "розділ").
section_word("гл", "глава").   section_word("табл", "таблиця"). section_word("рис", "рисунок").

%  valid_roman: canonical Roman numerals 1..3999.
roman_valid(Cs) :- Cs \== [], roman_value(Cs, N), N > 0, N < 4000, roman_of(N, Cs2), Cs2 == Cs.
roman_value(Cs, N) :- maplist(rv, Cs, Vs), roman_sum(Vs, N).
rv('I', 1). rv('V', 5). rv('X', 10). rv('L', 50). rv('C', 100). rv('D', 500). rv('M', 1000).
roman_sum([], 0).
roman_sum([V], V) :- !.
roman_sum([V, W|Vs], N) :- roman_sum([W|Vs], N0), ( V < W -> N is N0 - V ; N is N0 + V ).
roman_of(0, []) :- !.
roman_of(N, Cs) :-
    member(V-S, [1000-"M", 900-"CM", 500-"D", 400-"CD", 100-"C", 90-"XC", 50-"L", 40-"XL",
                 10-"X", 9-"IX", 5-"V", 4-"IV", 1-"I"]),
    N >= V, !, N1 is N - V, roman_of(N1, Rest), append(S, Rest, Cs).

% ---------------------------------------------------------------------------
% Symbols
% ---------------------------------------------------------------------------

normalize_symbols(T0, Out) :-
    foldl(symbol_replace, [
        "°C"-"градусів Цельсія", "°С"-"градусів Цельсія", "°F"-"градусів Фаренгейта",
        "℃"-"градусів Цельсія", "℉"-"градусів Фаренгейта", "°Ra"-"градусів Ранкіна",
        "°Ré"-"градусів Реомюра", "°Re"-"градусів Реомюра", "°De"-"градусів Деліля",
        "°Rø"-"градусів Ремера", "°Rō"-"градусів Ремера", "°R"-"градусів Ранкіна",
        "°K"-"кельвінів", "°К"-"кельвінів", "\x212a\"-"кельвінів", "±"-"плюс мінус",
        "≈"-"приблизно дорівнює", "≠"-"не дорівнює", "≤"-"менше або дорівнює",
        "≥"-"більше або дорівнює", "×"-"помножити на", "÷"-"поділити на",
        "="-"дорівнює", "<"-"менше", ">"-"більше", "‰"-"проміле",
        "§"-"параграф", "₿"-"біткоїн", "•"-" ", "·"-" ", "~"-"тильда",
        "&"-"і", "#"-"решітка", "_"-"нижнє підкреслення", "²"-"у квадраті",
        "³"-"у кубі", "№"-"номер" ], T0, T1),
    trim_spaces(T1, Out).

symbol_replace(S-W, In, Out) :-
    (   contains(In, S)
    ->  append([" ", W, " "], Rep), replace_all(S, Rep, In, Out)
    ;   Out = In
    ).

% ---------------------------------------------------------------------------
% Phone numbers
% ---------------------------------------------------------------------------

normalize_phones(Style, T0, Out) :-
    re_sub("(^|[^\\d.,])((?:\\+?380|00380|0)\\s*\\(?\\d{2}\\)?[\\-\\s]?\\d{3}[\\-\\s]?\\d{2}[\\-\\s]?\\d{2})(?:\\s*(?:доб\\.?|дод\\.?|ext\\.?|x)\\s*(\\d{1,6}))?(?!\\d)",
           T0, phone_cb(Style), T1),
    re_sub_flags("(^|[^\\d.,])((?:\\+|00)\\d{1,3}(?:[\\s().-]*\\d{1,4}){2,})(?:\\s*(?:доб\\.?|дод\\.?|ext\\.?|x)\\s*(\\d{1,6}))?(?!\\d)",
                 [i], T1, phone_cb(Style), Out).

phone_cb(Style, M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), m_cap(M, 3, Ext),
    read_phone(P, Style, PW),
    (   Ext == [] -> append(A, PW, R)
    ;   dbd(Ext, EW), cat([A, PW, " додатковий ", EW], R)
    ).

read_phone(Phone, Style, Out) :-
    ( Phone = ['0', '0'|_] -> Intl = true ; Intl = false ),
    include(digit, Phone, Ds0),
    phone_groups(Phone, Gs0),
    (   Intl == true
    ->  Ds0 = [_, _|Ds1],
        ( Gs0 = [G1|Gt] -> ( G1 = [_, _|G1r] -> true ; G1r = [] ), ( G1r == [] -> Gs = Gt ; Gs = [G1r|Gt] ) ; Gs = [] )
    ;   Ds1 = Ds0, Gs = Gs0
    ),
    ( length(Ds1, 10), Ds1 = ['0'|_] -> Ds = ['3', '8'|Ds1] ; Ds = Ds1 ),
    length(Ds, L),
    (   \+ ( L =:= 12, Ds = ['3', '8', '0'|_] )
    ->  (   ( Phone \= ['+'|_], Intl == false ; L < 7 ; L > 15 )
        ->  Out = Phone
        ;   (   ( Style == digit_by_digit ; length(Gs, NG), NG < 2 )
            ->  dbd(Ds, DW), append("плюс ", DW, Out)
            ;   maplist(read_group, Gs, GWs), unwords(["плюс"|GWs], Out)
            )
        )
    ;   Style == digit_by_digit
    ->  dbd(Ds, DW), append("плюс ", DW, Out)
    ;   Ds = [_, _, _, A1, A2, B1, B2, B3, C1, C2, D1, D2],
        maplist(read_seg, [[A1, A2], [B1, B2, B3], [C1, C2], [D1, D2]], Ws),
        unwords(["плюс", "триста вісімдесят"|Ws], Out)
    ).

phone_groups(Phone, Gs) :- pg(Phone, [], Gs).
pg([], Cur, Gs) :- ( Cur == [] -> Gs = [] ; reverse(Cur, G), Gs = [G] ).
pg([C|Cs], Cur, Gs) :-
    (   digit(C) -> pg(Cs, [C|Cur], Gs)
    ;   Cur == [] -> pg(Cs, [], Gs)
    ;   reverse(Cur, G), Gs = [G|Gs1], pg(Cs, [], Gs1)
    ).

read_group(G, W) :-
    length(G, L),
    ( ( L > 3 ; L > 1, G = ['0'|_] ) -> dbd(G, W) ; number_chars(N, G), nw(N, W) ).
read_seg(S, W) :-
    ( S = ['0', _|_] -> dbd(S, W) ; number_chars(N, S), nw(N, W) ).
