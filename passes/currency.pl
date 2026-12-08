%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(currency, [ normalize_known_acronyms/2, normalize_symbol_currency/2,
                      normalize_regional_currency_aliases/2, normalize_currency/2,
                      normalize_finance/3, currency_candidate/1, finance_candidate/1,
                      grouped_currency/1, amount_words/3 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/patterns').
:- use_module('../lib/readers').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/currency.rs: currencies (₴1234.56, 12 PLN, $3 млн),
    crypto tickers (0,5 BTC, BTC/UAH) and known acronyms (ПДВ, КМУ). */

amount_token("[+-]?(?:[1-9]\\d{0,2}(?:,\\d{3})+(?:\\.\\d{1,4})?|[1-9]\\d{0,2}(?:\\.\\d{3})+(?:,\\d{1,4})?|\\d+[.,]\\d{1,4}|\\d+|[.,]\\d{1,4})(?!\\d|[.,]\\d)").
raw_amount("(?:\\d{1,3}(?:[ ,.\\u{a0}]\\d{3})+(?:[.,]\\d+)?|\\d+(?:[.,]\\d+)?)").
generic_ticker("(?![0-9]{2,10}\\b)[A-Z0-9]{2,10}").

amount_group(G) :- amount_token(A), append(["(", A, ")"], G).

:- dynamic(cur_memo/2).
cm(Key, Goal, V) :- ( cur_memo(Key, V0) -> V = V0 ; call(Goal, V0), assertz(cur_memo(Key, V0)), V = V0 ).

% ---------------------------------------------------------------------------
% Candidates (pipeline.rs)
% ---------------------------------------------------------------------------

currency_candidate(T) :-
    (   cur_symbol_start(T), currency(_, Sym, _, _, _, _, _, _, _, _, _, _, _), Sym \== [], contains(T, Sym) -> true
    ;   lower(T, L),
        (   member(K, ["грн", "долар", "євро", "фунт", "злот", "франк", "єн", "юан", "крон", "лір",
                       "руп", "рубл", "вон", "реал", "ранд"]), contains(L, K) -> true
        ;   has_latin(L),                                   % ISO codes are Latin
            currency(Code, _, _, _, _, _, _, _, _, _, _, _, _), atom_chars(Code, C0), lower(C0, C), contains(L, C) -> true
        )
    ).

%  Some character of the text starts a currency symbol (set built once).
:- dynamic(cur_symbol_firsts/1).
cur_symbol_start(T) :-
    (   cur_symbol_firsts(Fs) -> true
    ;   findall(F, ( currency(_, [F|_], _, _, _, _, _, _, _, _, _, _, _) ), Fs0), sort(Fs0, Fs),
        assertz(cur_symbol_firsts(Fs))
    ),
    member(C, T), memberchk(C, Fs), !.

finance_candidate(T) :-
    (   memberchk('₿', T) -> true
    ;   has_latin(T), lower(T, L), finance_unit(Code, _, _, _, _, _), atom_chars(Code, C0), lower(C0, C),
        word_occurs(L, C) -> true
    ).
word_occurs(L, C) :-
    append(Pre, Rest, L), append(C, Post, Rest),
    ( Pre == [] -> true ; last(Pre, P), \+ ascii_word(P) ),
    ( Post = [N|_] -> \+ ascii_word(N) ; true ), !.
ascii_word(C) :- ( C @>= 'a', C @=< 'z' ; C @>= 'A', C @=< 'Z' ; C @>= '0', C @=< '9' ; C == '_' ), !.

grouped_currency(T) :-
    cm(grouped, mk_grouped, P), re_compile(P, [i], _), re_test_i(P, T).
mk_grouped(P) :- currency_token_alt(C),
    append(["(?:", C, ")\\s*[1-9]\\d{0,2}(?:(?:,\\d{3})+\\.\\d{1,4}|(?:\\.\\d{3})+,\\d{1,4})"], P).

% ---------------------------------------------------------------------------
% Known acronyms: ПДВ -> податок на додану вартість
% ---------------------------------------------------------------------------

normalize_known_acronyms(T0, Out) :-
    cm(acronyms, mk_acronyms, P), re_sub(P, T0, ka_acronym, Out).
mk_acronyms(P) :-
    findall(A, acronym(A, _), As), regex_alternation(As, Alt),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ])((?:", Alt, ")(?![А-Яа-яЄєІіЇїҐґ]))"], P).

ka_acronym(M, R) :-
    m_cap(M, 2, A),
    (   acronym(A, E)
    ->  m_cap(M, 1, P), m_prefix(M, Pre), append(Pre, P, B0), reverse(B0, RB), ka_drop(RB, RB1),
        (   ( RB1 == [] ; RB1 = [C|_], memberchk(C, ".!?") ) -> capitalize_first_letter(E, E1) ; E1 = E ),
        append(P, E1, R)
    ;   m_whole(M, R)
    ).
ka_drop([C|Cs], R) :- space_char(C), !, ka_drop(Cs, R).
ka_drop(Cs, Cs).

% ---------------------------------------------------------------------------
% "$3 млн", "3 млн грн" -> "3 млн доларів" (number words come later)
% ---------------------------------------------------------------------------

genitive_plural(Tok, Many) :-
    (   Tok == "грн" -> Many = "гривень"
    ;   currency(Code, Sym, _, _, _, Many0, _, _, _, _, _, _, _),
        ( atom_chars(Code, Tok) ; Sym \== [], Sym == Tok ) -> Many = Many0
    ).

normalize_symbol_currency(T0, Out) :-
    pattern(symbol_currency_prefix, P1), re_sub(P1, T0, sc_prefix, T1),
    pattern(symbol_currency_suffix, P2), re_sub(P2, T1, sc_suffix, Out).
sc_prefix(M, R) :-
    m_cap(M, 1, C), ( genitive_plural(C, N) -> m_cap(M, 2, A), m_cap(M, 3, Mu), cat([A, " ", Mu, " ", N], R) ; m_whole(M, R) ).
sc_suffix(M, R) :-
    m_cap(M, 3, C), ( genitive_plural(C, N) -> m_cap(M, 1, A), m_cap(M, 2, Mu), cat([A, " ", Mu, " ", N], R) ; m_whole(M, R) ).

normalize_regional_currency_aliases(T0, Out) :-
    re_sub_flags("(US\\$|CA\\$|AU\\$|NZ\\$|HK\\$|SG\\$|JP¥|CN¥|R\\$)", [i], T0, ra_alias, Out).
ra_alias(M, R) :- m_whole(M, W), lower(W, L), ( alias(L, C) -> R = C ; R = W ).
alias("us$", "USD"). alias("ca$", "CAD"). alias("au$", "AUD"). alias("nz$", "NZD").
alias("hk$", "HKD"). alias("sg$", "SGD"). alias("jp¥", "JPY"). alias("cn¥", "CNY"). alias("r$", "BRL").

% ---------------------------------------------------------------------------
% Amounts
% ---------------------------------------------------------------------------

%  amount_words(+Raw, +Code, -Chars)
amount_words(Raw, Code, Out) :-
    currency(Code, _, _, MO, MF, MM, MFem, SO, SF, SM, SFem, _, Minor0),
    atom_number(Minor0, Minor),
    exclude(==(' '), Raw, A0),
    (   A0 = [('-')|A1] -> Sign = "мінус " ; A0 = [('+')|A1] -> Sign = "плюс " ; A1 = A0, Sign = [] ),
    aw_normalize(A1, Minor, A),
    (   split_decimal(A, MainT, Frac) -> HasPos = true ; MainT = A, Frac = [], HasPos = false ),
    ( MainT == [] -> Main = 0 ; digits_value(MainT, Main) ),
    (   HasPos == true, Minor =:= 0
    ->  ( MainT == [] -> IP = ['0'] ; IP = MainT ),
        decimal_words(IP, Frac, W), cat([Sign, W, " ", MM], Out)
    ;   (   HasPos == true
        ->  length(Frac, FL), FL =< Minor, pad_zeros(Frac, Minor, F2), digits_value(F2, Sub)
        ;   Sub = 0
        ),
        ( MFem == '1' -> nw_g(Main, f, MW) ; nw(Main, MW) ),
        plural_form(Main, MO, MF, MM, MForm),
        cat([Sign, MW, " ", MForm], O1),
        (   Sub > 0
        ->  ( SFem == '1' -> nw_g(Sub, f, SW) ; nw(Sub, SW) ), plural_form(Sub, SO, SF, SM, SForm),
            cat([O1, " ", SW, " ", SForm], Out)
        ;   Out = O1
        )
    ).

pad_zeros(F, N, Out) :- length(F, L), ( L >= N -> Out = F ; append(F, ['0'], F1), pad_zeros(F1, N, Out) ).

%  Grouping vs decimal separators, as amount_words() decides them.
aw_normalize(A, Minor, Out) :-
    (   last_index(A, (','), C), last_index(A, ('.'), D)
    ->  ( C > D -> G = ('.') ; G = (',') ), exclude(==(G), A, Out)
    ;   ( memberchk((','), A) -> S = (',') ; S = ('.') ),
        (   first_index(A, S, F), last_index(A, S, L)
        ->  length(A, Len),
            (   F =\= L
            ->  Trailing is Len - L - 1,
                \+ ( Trailing > Minor, Trailing =\= 3 ),
                ( Trailing =:= Minor -> KeepLast = true ; KeepLast = false ),
                drop_seps(A, 0, S, L, KeepLast, Out)
            ;   F >= 1, F =< 3, A \= ['0'|_], Len - F - 1 =:= 3, Minor =\= 3
            ->  drop_seps(A, 0, S, -1, false, Out)
            ;   Out = A
            )
        ;   Out = A
        )
    ).

drop_seps([], _, _, _, _, []).
drop_seps([C|Cs], I, S, L, Keep, Out) :-
    I1 is I + 1,
    (   C == S, \+ ( I =:= L, Keep == true ) -> Out = Out1 ; Out = [C|Out1] ),
    drop_seps(Cs, I1, S, L, Keep, Out1).

first_index(L, X, I) :- nth0(I, L, X), !.
last_index(L, X, I) :- reverse(L, R), first_index(R, X, J), length(L, N), I is N - 1 - J.

starts_inside_number(Prefix) :- last(Prefix, C), ( digit(C) ; C == ('.') ; C == (',') ), !.

% ---------------------------------------------------------------------------
% normalize_currency
% ---------------------------------------------------------------------------

normalize_currency(T0, Out) :-
    normalize_regional_currency_aliases(T0, T1),
    currency_token_alt(CT),
    append(["([+-])\\s*(", CT, ")\\s*(?=\\d)"], P1), re_sub_flags(P1, [i], T1, nc_signed_prefix, T2),
    append(["\\((", CT, ")\\s*(\\d+(?:[.,]\\d{1,4})?)\\)"], P2), re_sub_flags(P2, [i], T2, nc_accounting_prefix, T3),
    append(["\\((\\d+(?:[.,]\\d{1,4})?)\\s*(", CT, ")\\)"], P3), re_sub_flags(P3, [i], T3, nc_accounting, T4),
    findall(Code, currency(Code, _, _, _, _, _, _, _, _, _, _, _, _), Codes),
    foldl(currency_pass, Codes, T4, T5),
    amount_group(AG), currency_code_alt(CC),
    append([AG, "\\s*(", CC, ")(?![A-Za-zА-Яа-яЄєІіЇїҐґ])"], P6), re_sub_flags(P6, [i], T5, nc_suffix_code, T6),
    append(["(", CC, ")\\s*", AG, "(?![A-Za-zА-Яа-яЄєІіЇїҐґ])"], P7), re_sub_flags(P7, [i], T6, nc_prefix_code, Out).

nc_signed_prefix(M, R) :- m_cap(M, 2, C), m_cap(M, 1, S), append(C, S, R).
nc_accounting_prefix(M, R) :- m_cap(M, 2, A), m_cap(M, 1, C), cat(["-", A, " ", C], R).
nc_accounting(M, R) :- m_cap(M, 1, A), m_cap(M, 2, C), cat(["-", A, " ", C], R).

currency_pass(Code, T0, Out) :-
    currency(Code, Sym, WordRe, _, _, _, _, _, _, _, _, Trailing, _),
    (   cur_present(T0, Sym, WordRe)
    ->  cm(cur(Code), cur_patterns(Code), Ps),
        foldl(apply_currency_pattern(Code), Ps, T0, Out)
    ;   Out = T0
    ),
    _ = Trailing.

cur_present(T, Sym, WordRe) :-
    (   Sym \== [], contains(T, Sym) -> true
    ;   WordRe \== [], word_stem(WordRe, Stem), Stem \== [], contains(T, Stem)
    ).
word_stem([C|Cs], [C|S]) :- \+ memberchk(C, "()|?"), !, word_stem(Cs, S).
word_stem(_, []).

cur_patterns(Code, Ps) :-
    currency(Code, Sym0, WordRe, _, _, _, _, _, _, _, _, Trailing, _),
    pt_escape_sym(Sym0, Sym), amount_group(AG),
    (   WordRe \== [], Sym \== [] -> append([AG, "\\s*(", WordRe, "(?![а-яіїєґ])|", Sym, ")"], P), P1s = [P-[i]]
    ;   WordRe \== [] -> append([AG, "\\s*(", WordRe, "(?![а-яіїєґ]))"], P), P1s = [P-[i]]
    ;   Sym \== [] -> append([AG, "\\s*(?:", Sym, ")"], P), P1s = [P-[]]
    ;   P1s = []
    ),
    (   Sym \== []
    ->  append([Sym, "\\s*", AG], P2), P2s = [P2-[]],
        ( Trailing == '1' -> append(["(\\d+)\\s*", Sym], P3), P3s = [P3-[]] ; P3s = [] )
    ;   P2s = [], P3s = []
    ),
    append([P1s, P2s, P3s], Ps).

pt_escape_sym([], []).
pt_escape_sym([C|Cs], Out) :-
    ( memberchk(C, "\\-[]{}()*+?.,^$|# ") -> Out = [('\\'), C|Out1] ; Out = [C|Out1] ),
    pt_escape_sym(Cs, Out1).

apply_currency_pattern(Code, P-Flags, T0, Out) :- re_sub_flags(P, Flags, T0, cur_amount(Code), Out).

cur_amount(Code, M, R) :-
    m_prefix(M, Pre),
    (   starts_inside_number(Pre) -> m_whole(M, R)
    ;   m_cap(M, 1, A), amount_words(A, Code, W) -> R = W
    ;   m_whole(M, R)
    ).

nc_suffix_code(M, R) :-
    m_prefix(M, Pre),
    (   starts_inside_number(Pre) -> m_whole(M, R)
    ;   m_cap(M, 2, C0), code_of(C0, Code), m_cap(M, 1, A), amount_words(A, Code, W) -> R = W
    ;   m_whole(M, R)
    ).
nc_prefix_code(M, R) :-
    (   m_cap(M, 1, C0), code_of(C0, Code), m_cap(M, 2, A), amount_words(A, Code, W) -> R = W
    ;   m_whole(M, R)
    ).

code_of(C0, Code) :- maplist(upper_char, C0, U), atom_chars(Code, U), currency(Code, _, _, _, _, _, _, _, _, _, _, _, _), !.

% ---------------------------------------------------------------------------
% Finance tickers (BTC, ETH, ...)
% ---------------------------------------------------------------------------

currency_many(Code, Many) :- currency(Code, _, _, _, _, Many, _, _, _, _, _, _, _), !.

ticker_words(T, Out) :-
    maplist(upper_char, T, U), atom_chars(Code, U),
    (   finance_unit(Code, _, _, Many, _, _) -> Out = Many
    ;   currency_many(Code, Many) -> Out = Many
    ;   maplist(ticker_char, U, Ps), unwords(Ps, Out)
    ).
ticker_char(C, W) :- ( digit(C) -> number_chars(N, [C]), nw(N, W) ; spell_identifier_letters([C], W) ).

%  canonical_amount(+Raw, -Amount): grouping removed, decimal point as '.'
canonical_amount(Raw, Out) :-
    exclude(ca_space, Raw, A),
    (   last_index(A, (','), C), last_index(A, ('.'), D)
    ->  ( C > D -> G = ('.') ; G = (',') ), exclude(==(G), A, A1),
        ( G == ('.') -> replace_last(A1, (','), ('.'), Out0) ; Out0 = A1 )
    ;   \+ memberchk((','), A), \+ memberchk(('.'), A) -> Out0 = A
    ;   ( memberchk((','), A) -> S = (',') ; S = ('.') ),
        first_index(A, S, F), last_index(A, S, L), length(A, Len),
        (   F =:= L -> ( Len - F - 1 =:= 3, \+ ( length(P0, F), append(P0, _, A), P0 == ['0'] ) -> Grouped = true ; Grouped = false )
        ;   split_on(S, A, [_|Groups]), ( forall(member(Gp, Groups), length(Gp, 3)) -> Grouped = true ; Grouped = false )
        ),
        (   Grouped == true -> exclude(==(S), A, Out0)
        ;   F =\= L -> fail
        ;   S == (',') -> replace_last(A, (','), ('.'), Out0)
        ;   Out0 = A
        )
    ),
    ( append(IP, [('.')|_], Out0) -> true ; IP = Out0 ),
    digits_value(IP, _),
    Out = Out0.
ca_space(C) :- ( C == ' ' ; C == '\xa0\' ).
replace_last(L, X, Y, Out) :- reverse(L, R), ( append(B, [X|A], R), \+ memberchk(X, B) -> append(B, [Y|A], R2), reverse(R2, Out) ; Out = L ).

render_amount(Raw, Ticker, Sign, Out) :-
    maplist(upper_char, Ticker, U), atom_chars(Code, U),
    \+ currency_many(Code, _),
    canonical_amount(Raw, Amount),
    ( Sign == "-" -> SW = "мінус " ; Sign == "+" -> SW = "плюс " ; SW = [] ),
    (   finance_unit(Code, One, Few, Many, Dec, Fem)
    ->  ( Fem == '1' -> F = true ; F = false ), finance_amount_words(Amount, One, Few, Many, Dec, F, W)
    ;   ticker_words(U, Sp), finance_amount_words(Amount, Sp, Sp, Sp, Sp, false, W)
    ),
    append(SW, W, Out).

normalize_finance(IncludeGeneric, T0, Out) :-
    raw_amount(RA),
    append(["₿\\s*([+-]?)(", RA, ")"], P1), re_sub(P1, T0, fi_btc_prefix, T1),
    append(["([+-]?)(", RA, ")\\s*₿"], P2), re_sub(P2, T1, fi_btc_suffix, T2),
    cm(recognized_alt, mk_recognized_alt, RT),
    append(["\\b(", RT, ")/(", RT, ")\\b"], P3), re_sub_flags(P3, [i], T2, fi_known_pair, T3),
    cm(ticker_alt, mk_ticker_alt, TA),
    finance_amounts(T3, TA, [i], TA, T4),
    (   IncludeGeneric == false -> Out = T4
    ;   generic_ticker(GT),
        append(["\\b(", GT, ")/(", GT, ")\\b"], P5), re_sub(P5, T4, fi_pair, T5),
        finance_amounts(T5, GT, [], "(?!)", Out)
    ).

mk_ticker_alt(P) :- findall(K, (finance_unit(C, _, _, _, _, _), atom_chars(C, K)), Ks), regex_alternation(Ks, P).
mk_recognized_alt(P) :-
    findall(K, ( finance_unit(C, _, _, _, _, _), atom_chars(C, K)
               ; currency(C, _, _, _, _, _, _, _, _, _, _, _, _), atom_chars(C, K) ), Ks),
    regex_alternation(Ks, P).

fi_btc_prefix(M, R) :- m_cap(M, 1, S), m_cap(M, 2, A), cat([S, A, " BTC"], R).
fi_btc_suffix(M, R) :- m_cap(M, 1, S), m_cap(M, 2, A), cat([S, A, " BTC"], R).
fi_known_pair(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), ticker_words(A, AW), ticker_words(B, BW), cat([AW, " до ", BW], R).

recognized(T) :- maplist(upper_char, T, U), atom_chars(C, U), ( finance_unit(C, _, _, _, _, _) -> true ; currency_many(C, _) ).
fi_pair(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, B),
    ( ( recognized(A) ; recognized(B) ) -> S = " до " ; S = " слеш " ),
    ticker_words(A, AW), ticker_words(B, BW), cat([AW, S, BW], R).

finance_amounts(T0, TickerPat, Flags, PrefixPat, Out) :-
    raw_amount(RA),
    append(["(^|[^\\wА-Яа-яЄєІіЇїҐґ])([+-]?)((?:", RA, "))\\s*(", TickerPat, ")\\b"], P1),
    re_sub_flags(P1, Flags, T0, fi_suffix, T1),
    append(["\\b(", PrefixPat, ")\\s*([+-]?)((?:", RA, "))(?![\\w.,])"], P2),
    re_sub_flags(P2, Flags, T1, fi_prefix, Out).

fi_suffix(M, R) :-
    m_cap(M, 3, A), m_cap(M, 4, T), m_cap(M, 2, S),
    ( render_amount(A, T, S, W) -> m_cap(M, 1, P), append(P, W, R) ; m_whole(M, R) ).
fi_prefix(M, R) :-
    m_cap(M, 3, A), m_cap(M, 1, T), m_cap(M, 2, S),
    ( render_amount(A, T, S, W) -> R = W ; m_whole(M, R) ).
