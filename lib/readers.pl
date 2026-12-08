%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(readers, [ signed_number_words/4, decimal_words/3, decimal_words_or_digits/3,
                     say_fraction/3, hours_words/2, minutes_words/3, read_measurement_quantity/3,
                     finance_amount_words/7, spell_identifier_letters/2, latin_letter_name/2, uk_letter_name/2,
                     read_identifier_number/2, read_identifier_segment/2,
                     read_structured_identifier/2, temperature_scale/2,
                     temperature_quantity_words/4, temperature_range_unit/3, scale_info/5,
                     range_connector/5, take_sign/3, num_case_words/4, ow/3,
                     split_decimal/3 ]).
:- use_module(chars).
:- use_module(util).
:- use_module(numbers).
:- use_module(lexicon).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of the crate's readers.rs, the number helpers of numbers.rs and
    temperature.rs: shared ways of reading amounts, identifiers and signs. */

%  ow(+N, +CrateForm, -Chars): ordinal words; the crate's "prep" is our loc.
ow(N, prep, W) :- !, ord_w(N, loc, W).
ow(N, F, W) :- ord_w(N, F, W).

%  num_case_words(+N, +CrateCase, +Gender, -Chars): number_words_for_case
%  (only "gen" changes the case, like the crate).
num_case_words(N, gen, G, W) :- !, nw_case(N, G, gen, W).
num_case_words(N, _, G, W) :- nw_g(N, G, W).

%  take_sign(+Token, -SignWords, -Rest)
take_sign([('-')|R], "мінус ", R) :- !.
take_sign(['−'|R], "мінус ", R) :- !.
take_sign(['–'|R], "мінус ", R) :- !.
take_sign(['—'|R], "мінус ", R) :- !.
take_sign([('+')|R], "плюс ", R) :- !.
take_sign(T, [], T).

%  split_decimal(+Token, -Int, -Frac): first '.' or ','
split_decimal(T, I, F) :- append(I, [S|F], T), ( S == ('.') ; S == (',') ), !.

%  decimal_words(+IntDigits, +FracDigits, -Chars): decimal_to_words (fails on > 6 places)
decimal_words(I, F, W) :-
    I \== [],                          % the crate's decimal_to_words needs an integer part
    length(F, P), P >= 1, P =< 6,
    digits_value(I, IN), digits_value(F, FN),
    once(phrase(decimal(IN, FN, P, nom), Ws)), unwords(Ws, W).

decimal_words_or_digits(I, F, W) :-
    (   decimal_words(I, F, W0) -> W = W0
    ;   ( I == [] -> I1 = ['0'] ; I1 = I ), nw_digits(I1, IW), dbd(F, FW), cat([IW, " кома ", FW], W)
    ).

%  signed_number_words(+Token, +Case(nom|gen|...), +Gender, -Chars)
signed_number_words(Token, Case, G, Out) :-
    take_sign(Token, Sign, T),
    (   split_decimal(T, I0, F)
    ->  ( I0 == [] -> I = ['0'] ; I = I0 ),
        digits_value(I, IN), digits_value(F, FN), length(F, P), P >= 1, P =< 6,
        (   Case == gen
        ->  once(phrase(decimal(IN, FN, P, gen), Ws)), unwords(Ws, W)
        ;   decimal_words(I0, F, W)
        )
    ;   digits_value(T, N), num_case_words(N, Case, G, W)
    ),
    append(Sign, W, Out).

%  say_fraction(+Num, +Den, -Chars): "три четвертих", "одна друга"
say_fraction(N, D, W) :-
    nw_g(N, f, NW),
    ( N mod 10 =:= 1, N mod 100 =\= 11 -> F = nom_f ; F = pl ),
    ow(D, F, DW), cat([NW, " ", DW], W).

hours_words(H, W) :- nw_g(H, f, NW), plural_form(H, "година", "години", "годин", F), cat([NW, " ", F], W).

minutes_words(N, Kind, W) :-
    nw_g(N, f, NW),
    ( Kind == minute -> plural_form(N, "хвилина", "хвилини", "хвилин", F)
    ; plural_form(N, "секунда", "секунди", "секунд", F) ),
    cat([NW, " ", F], W).

%  read_measurement_quantity(+NumToken, +UnitKeyAtom, -Chars)
read_measurement_quantity(Num0, Key, Out) :-
    unit(Key, One, Few, Many, Dec, G),
    (   Num0 = [('-')|Num] -> Sign = "мінус "
    ;   Num0 = [('+')|Num] -> Sign = "плюс "
    ;   Num = Num0, Sign = []
    ),
    (   split_decimal(Num, I, F)
    ->  decimal_words_or_digits(I, F, W), cat([Sign, W, " ", Dec], Out)
    ;   digits_value(Num, N)
    ->  ( G == f -> nw_g(N, f, W) ; nw(N, W) ),
        plural_form(N, One, Few, Many, Form), cat([Sign, W, " ", Form], Out)
    ;   dbd(Num, W), cat([Sign, W, " ", Many], Out)
    ).

%  finance_amount_words(+Amount, +One, +Few, +Many, +Decimal, +Feminine(true|false), -Chars)
finance_amount_words(A0, One, Few, Many, Dec, Fem, Out) :-
    exclude(==(' '), A0, A),
    (   split_decimal(A, I, F)
    ->  decimal_words_or_digits(I, F, W), cat([W, " ", Dec], Out)
    ;   ( digits_value(A, N) -> true ; leading_value(A, N) ),
        ( Fem == true -> nw_g(N, f, W) ; nw(N, W) ),
        plural_form(N, One, Few, Many, Form), cat([W, " ", Form], Out)
    ).
leading_value(A, N) :- lv(A, Ds), ( Ds == [] -> N = 0 ; number_chars(N, Ds) ).
lv([C|Cs], [C|Ds]) :- digit(C), !, lv(Cs, Ds).
lv(_, []).

latin_letter_name('A', "ей").  latin_letter_name('B', "бі").  latin_letter_name('C', "сі").
latin_letter_name('D', "ді").  latin_letter_name('E', "і").   latin_letter_name('F', "еф").
latin_letter_name('G', "джі"). latin_letter_name('H', "ейч"). latin_letter_name('I', "ай").
latin_letter_name('J', "джей"). latin_letter_name('K', "кей"). latin_letter_name('L', "ел").
latin_letter_name('M', "ем").  latin_letter_name('N', "ен").  latin_letter_name('O', "оу").
latin_letter_name('P', "пі").  latin_letter_name('Q', "к'ю"). latin_letter_name('R', "ар").
latin_letter_name('S', "ес").  latin_letter_name('T', "ті").  latin_letter_name('U', "ю").
latin_letter_name('V', "ві").  latin_letter_name('W', "дабл ю"). latin_letter_name('X', "екс").
latin_letter_name('Y', "вай"). latin_letter_name('Z', "зед").

%  spell_identifier_letters(+Letters, -Chars): "AB" -> "ей бі", "КВ" -> "ка ве"
spell_identifier_letters(Ls, Out) :- sil(Ls, Names), unwords(Names, Out).
sil([], []).
sil([C|Cs], Ns) :-
    (   latin(C) -> upper_char(C, U), latin_letter_name(U, N), Ns = [N|Ns1]
    ;   upper_char(C, U), uk_letter_name(U, N) -> Ns = [N|Ns1]
    ;   Ns = Ns1
    ),
    sil(Cs, Ns1).

uk_letter_name('А', "а").  uk_letter_name('Б', "бе").  uk_letter_name('В', "ве").  uk_letter_name('Г', "ге").
uk_letter_name('Ґ', "ґе"). uk_letter_name('Д', "де").  uk_letter_name('Е', "е").   uk_letter_name('Є', "є").
uk_letter_name('Ж', "же"). uk_letter_name('З', "зе").  uk_letter_name('И', "и").   uk_letter_name('І', "і").
uk_letter_name('Ї', "ї").  uk_letter_name('Й', "йот"). uk_letter_name('К', "ка").  uk_letter_name('Л', "ел").
uk_letter_name('М', "ем"). uk_letter_name('Н', "ен").  uk_letter_name('О', "о").   uk_letter_name('П', "пе").
uk_letter_name('Р', "ер"). uk_letter_name('С', "ес").  uk_letter_name('Т', "те").  uk_letter_name('У', "у").
uk_letter_name('Ф', "еф"). uk_letter_name('Х', "ха").  uk_letter_name('Ц', "це").  uk_letter_name('Ч', "че").
uk_letter_name('Ш', "ша"). uk_letter_name('Щ', "ща").  uk_letter_name('Ь', "м'який знак").
uk_letter_name('Ю', "ю").  uk_letter_name('Я', "я").

read_identifier_number(Ds, W) :-
    length(Ds, L),
    ( ( L > 4 ; L > 1, Ds = ['0'|_] ) -> dbd(Ds, W) ; number_chars(N, Ds), nw(N, W) ).

%  Roman letters in an identifier read as an ordinal: "VIII" -> "восьмий"
read_roman_identifier_segment(Ls, W) :-
    maplist(upper_char, Ls, U), forall(member(C, U), memberchk(C, "IVXLCDM")),
    rd_roman_valid(U), rd_roman_value(U, N), ow(N, nom_m, W).

rd_roman_value(Cs, N) :- maplist(rd_rv, Cs, Vs), rd_sum(Vs, N).
rd_rv('I', 1). rd_rv('V', 5). rd_rv('X', 10). rd_rv('L', 50). rd_rv('C', 100). rd_rv('D', 500). rd_rv('M', 1000).
rd_sum([], 0).
rd_sum([V], V) :- !.
rd_sum([V, W|Vs], N) :- rd_sum([W|Vs], N0), ( V < W -> N is N0 - V ; N is N0 + V ).
rd_roman_valid(Cs) :- Cs \== [], rd_roman_value(Cs, N), N > 0, N < 4000, rd_roman_of(N, C2), C2 == Cs.
rd_roman_of(0, []) :- !.
rd_roman_of(N, Cs) :-
    member(V-S, [1000-"M", 900-"CM", 500-"D", 400-"CD", 100-"C", 90-"XC", 50-"L", 40-"XL",
                 10-"X", 9-"IX", 5-"V", 4-"IV", 1-"I"]),
    N >= V, !, N1 is N - V, rd_roman_of(N1, R), append(S, R, Cs).

rd_is_uk(C) :- ( uk_letter(C) -> true ; C == '’' ).

read_identifier_segment(Seg, Out) :- ris(Seg, [], [], Parts), unwords(Parts, Out).
ris([], Ds, Ls, Parts) :- flush(Ds, Ls, Parts, []).
ris([C|Cs], Ds, Ls, Parts) :-
    (   digit(C) -> flush_l(Ls, Parts, P1), ris(Cs, [C|Ds], [], P1)
    ;   ( latin(C) ; rd_is_uk(C) ) -> flush_d(Ds, Parts, P1), ris(Cs, [], [C|Ls], P1)
    ;   flush(Ds, Ls, Parts, P1), ris(Cs, [], [], P1)
    ).
flush(Ds, Ls, P, T) :- flush_d(Ds, P, P1), flush_l(Ls, P1, T).
flush_d([], P, P) :- !.
flush_d(Ds, [W|P], P) :- reverse(Ds, D), read_identifier_number(D, W).
flush_l([], P, P) :- !.
flush_l(Ls, [W|P], P) :-
    reverse(Ls, L),
    ( read_roman_identifier_segment(L, W0) -> W = W0 ; spell_identifier_letters(L, W) ).

read_structured_identifier(V, Out) :- rsi(V, [], Parts), unwords(Parts, Out).
rsi([], Cur, Parts) :- ( Cur == [] -> Parts = [] ; reverse(Cur, S), read_identifier_segment(S, W), Parts = [W] ).
rsi([C|Cs], Cur, Parts) :-
    (   ( digit(C) ; latin(C) ; rd_is_uk(C) ) -> rsi(Cs, [C|Cur], Parts)
    ;   ( Cur == [] -> Parts = P1 ; reverse(Cur, S), read_identifier_segment(S, W), Parts = [W|P1] ),
        (   C == ('/') -> P1 = ["слеш"|P2]
        ;   memberchk(C, "-‑–—") -> P1 = ["дефіс"|P2]
        ;   P1 = P2
        ),
        rsi(Cs, [], P2)
    ).

% ---------------------------------------------------------------------------
% Temperature
% ---------------------------------------------------------------------------

%  scale_info(Kind, GenitiveName, One, Few, Many) ; decimal unit via scale_decimal/2
scale_info(celsius,    "Цельсія",    "градус", "градуси", "градусів").
scale_info(fahrenheit, "Фаренгейта", "градус", "градуси", "градусів").
scale_info(rankine,    "Ранкіна",    "градус", "градуси", "градусів").
scale_info(reaumur,    "Реомюра",    "градус", "градуси", "градусів").
scale_info(delisle,    "Деліля",     "градус", "градуси", "градусів").
scale_info(newton,     "Ньютона",    "градус", "градуси", "градусів").
scale_info(romer,      "Ремера",     "градус", "градуси", "градусів").
scale_info(kelvin,     [],           "кельвін", "кельвіни", "кельвінів").
scale_decimal(kelvin, "кельвіна") :- !.
scale_decimal(_, "градуса").

temperature_scale(S, Kind) :-
    lower(S, L), exclude(space_char, L, C),
    ( contains(L, "град") -> Named = true ; Named = false ),
    (   ( contains(L, "кельв") ; memberchk(C, ["k", "к", "\x212a\", "°k", "°к"]) ; Named == true, ends_any(C, ["k", "к"]) )
    ->  Kind = kelvin
    ;   ( contains(L, "реомюр") ; memberchk(C, ["°re", "°ré", "°rÉ"]) ; Named == true, ends_any(C, ["re", "ré", "rÉ"]) )
    ->  Kind = reaumur
    ;   ( contains(L, "деліл") ; C == "°de" ; Named == true, ends_with(C, "de") )
    ->  Kind = delisle
    ;   ( contains(L, "ньютон") ; C == "°n" )
    ->  Kind = newton
    ;   ( contains(L, "ремер") ; memberchk(C, ["°rø", "°rØ", "°rō", "°rŌ"]) ; Named == true, ends_any(C, ["rø", "rØ", "rō", "rŌ"]) )
    ->  Kind = romer
    ;   ( contains(L, "ранкін") ; memberchk(C, ["°r", "°ra"]) ; Named == true, ends_any(C, ["r", "ra"]) )
    ->  Kind = rankine
    ;   ( contains(L, "фаренгейт") ; memberchk(C, ["f", "°f", "℉"]) ; Named == true, ends_with(C, "f") )
    ->  Kind = fahrenheit
    ;   ( contains(L, "цельс") ; contains(L, "celsius") ; memberchk(C, ["c", "с", "°c", "°с", "℃"]) ; Named == true, ends_any(C, ["c", "с"]) )
    ->  Kind = celsius
    ).
ends_any(C, Ss) :- member(S, Ss), ends_with(C, S), !.

temperature_quantity_words(Token, Kind, Case, Out) :-
    signed_number_words(Token, Case, m, W),
    scale_info(Kind, Name, One, Few, Many),
    ( Name == [] -> NameW = [] ; append(" ", Name, NameW) ),
    (   ( memberchk('.', Token) ; memberchk(',', Token) )
    ->  scale_decimal(Kind, Dec), cat([W, " ", Dec, NameW], Out)
    ;   take_sign(Token, _, U), digits_value(U, V),
        ( Case == gen -> Unit = Many ; plural_form(V, One, Few, Many, Unit) ),
        cat([W, " ", Unit, NameW], Out)
    ).

temperature_range_unit(Upper, Kind, Unit) :-
    scale_decimal(Kind, Dec), scale_info(Kind, _, _, _, Many),
    (   ( memberchk('.', Upper) ; memberchk(',', Upper) ) -> Unit = Dec
    ;   take_sign(Upper, _, U), digits_value(U, V), V mod 10 =:= 1, V mod 100 =\= 11 -> Unit = Dec
    ;   Unit = Many
    ).

%  range_connector(+Style, +Low, +High, +ExplicitFromTo, -Chars)
range_connector(Style, Low, High, Explicit, Out) :-
    (   ( Style == from_to ; Explicit == true ) -> cat(["від ", Low, " до ", High], Out)
    ;   cat([Low, " ", High], Out)
    ).
