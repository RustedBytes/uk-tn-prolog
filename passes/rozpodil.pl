%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(rozpodil, [ tokenize/2, split_sentences/2 ]).
:- use_module('../lib/chars').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of the crate's rozpodil module: Ukrainian tokenization and sentence
    splitting with offsets. Both return sub(Start, Stop, Chars) with UTF-8
    byte offsets into the input, like the crate's Substring. */

% ---------------------------------------------------------------------------
% Character classes (rozpodil/chars.rs)
% ---------------------------------------------------------------------------

rz_space(C) :- memberchk(C, [' ', '\t', '\n', '\r', '\f', '\v', '\xa0\']).
rz_digit(C) :- C @>= '0', C @=< '9'.
rz_latin(C) :- ( C @>= 'a', C @=< 'z' -> true ; C @>= 'A', C @=< 'Z' ).
rz_uk(C) :-
    char_code(C, X),
    ( X >= 0x430, X =< 0x44F -> true ; X >= 0x410, X =< 0x42F -> true
    ; memberchk(X, [0x491, 0x490, 0x454, 0x404, 0x456, 0x406, 0x457, 0x407]) ).
rz_alpha(C) :- ( rz_latin(C) -> true ; rz_uk(C) ).
rz_uk_apostrophe(C) :- memberchk(C, ['\'', '’', 'ʼ', '`']).
rz_word_mark(C) :- ( C == '_' ; C == ('-') ), !.
rz_extra(C) :- ( memberchk(C, "ÅåğĞ") -> true ; char_code(C, X), X >= 0x370, X =< 0x3FF ).
rz_word_letter(C) :- ( rz_alpha(C) -> true ; C == '_' -> true ; rz_extra(C) ).
rz_python_alpha(C) :- ( rz_alpha(C) -> true ; rz_extra(C) ).
rz_word_cp(C) :- ( rz_word_letter(C) -> true ; rz_digit(C) ).

rz_lower_cp(C, L) :-
    char_code(C, X),
    (   ( X >= 0'A, X =< 0'Z ; X >= 0x410, X =< 0x42F ; X >= 0x391, X =< 0x3A9 ) -> Y is X + 32, char_code(L, Y)
    ;   C == 'Ґ' -> L = 'ґ' ; C == 'Є' -> L = 'є' ; C == 'І' -> L = 'і' ; C == 'Ї' -> L = 'ї'
    ;   C == 'Å' -> L = 'å' ; C == 'Ğ' -> L = 'ğ'
    ;   L = C
    ).
rz_lower_text(T, L) :- maplist(rz_lower_au, T, L).
rz_lower_au(C, L) :-
    char_code(C, X),
    (   ( X >= 0'A, X =< 0'Z ; X >= 0x410, X =< 0x42F ) -> Y is X + 32, char_code(L, Y)
    ;   C == 'Ґ' -> L = 'ґ' ; C == 'Є' -> L = 'є' ; C == 'І' -> L = 'і' ; C == 'Ї' -> L = 'ї'
    ;   L = C
    ).

rz_lower_alpha(T) :- T \== [], forall(member(C, T), (rz_python_alpha(C), rz_lower_cp(C, C))).
rz_upper_one([C]) :- rz_python_alpha(C), rz_lower_cp(C, L), L \== C.

%  smile_at(+Chars, -Len): "=(", ":-)", ";))" at the start of Chars.
rz_smile_len([C|Cs], Len) :-
    memberchk(C, "=:;"),
    ( Cs = [('-')|R] -> D = 1 ; R = Cs, D = 0 ),
    rz_parens(R, 0, N), N > 0, Len is 1 + D + N.
rz_parens([C|Cs], N0, N) :- N0 < 3, ( C == '(' ; C == ')' ), !, N1 is N0 + 1, rz_parens(Cs, N1, N).
rz_parens(_, N, N).

% ---------------------------------------------------------------------------
% Indexed text: arr(N, Term) with arg(I+1, Term, Char)
% ---------------------------------------------------------------------------

mk_arr(Cs, arr(N, T)) :- length(Cs, N), T =.. [t|Cs].
at(arr(_, T), I, C) :- I1 is I + 1, arg(I1, T, C).
slice(arr(_, T), I, J, S) :- ( I >= J -> S = [] ; findall(C, (between(I, J, K), K < J, K1 is K + 1, arg(K1, T, C)), S) ).
from(arr(N, T), I, S) :- slice(arr(N, T), I, N, S).

% ---------------------------------------------------------------------------
% Abbreviations (rozpodil/abbrev.rs)
% ---------------------------------------------------------------------------

rz_trailing(W) :- memberchk(W, ["тис", "млн", "млрд", "грн", "коп", "проц", "га", "кг", "г", "т", "куб", "кв", "км", "м",
    "см", "мм", "л", "год", "хв", "сек", "ст", "р", "рр", "с", "к", "руб", "крб", "co", "corp",
    "inc", "ed", "al", "мон", "моз", "мвс", "сбу", "нбу", "дпс", "дбр", "набу", "назк", "ова",
    "ода", "рда", "кмда", "мкм", "нм", "квт", "мвт", "шт", "од", "екз", "вс", "оаск", "єрдр", "ecli"]).
rz_leading(W) :- memberchk(W, ["ст", "укр", "англ", "нім", "фр", "італ", "грец", "лат", "mr", "mrs", "ms", "dr", "vs",
    "св", "проф", "акад", "доц", "канд", "д-р", "ред", "гр", "ім", "тов", "п", "пп", "ч", "чч",
    "гл", "абз", "пт", "no", "просп", "пр", "вул", "ш", "м", "смт", "с", "обл", "р-н", "корп",
    "пер", "пл", "буд", "кв", "оф", "каб", "літ", "р", "а", "оз", "г", "напр", "дод", "юр",
    "фіз", "тел", "тобто", "див", "розд", "табл", "мал", "рис", "пор", "упоряд", "мкр", "наб",
    "пров", "шос", "бул", "деп", "пост", "наказ", "підп", "арк", "вип", "стор", "ухв", "ріш",
    "провадж", "спр", "поз", "позов", "відп", "заявн", "оск", "адмін", "крим", "цив", "госп",
    "док", "прим", "перекл", "вид", "т", "тт", "зб", "зош", "журн", "газ", "асист", "викл",
    "зав", "лаб", "інж", "н", "чл.-кор", "м-н", "ж/м", "в/ч", "остр", "річ", "станц", "залізн",
    "бл", "прибл", "зокр", "порівн", "підрозд", "тр", "скаржн", "кк", "кпк", "цк", "цпк", "гк",
    "гпк", "кас", "купап", "кзпп", "пку", "мку", "зку", "ску", "вс", "вп", "кцс", "кгс", "ккс",
    "оаск", "v", "єрдр", "ecli"]).
rz_other(W) :- memberchk(W, ["скор", "рис", "винят", "прим", "заст", "жарт"]).
rz_initials(W) :- memberchk(W, ["дж", "ed"]).
rz_leading_pair(W) :- memberchk(W, ["т е", "т к", "т н", "и о", "к н", "к п", "п н", "к т", "л д", "і т", "ст ст", "а с"]).
rz_pair(W) :- memberchk(W, ["т п", "т д", "у е", "н э", "p m", "a m", "с г", "р х", "с ш", "з д", "л с", "ч т", "т е",
    "т к", "т н", "и о", "к н", "к п", "п н", "к т", "л д", "ед ч", "мн ч", "повел накл",
    "жен рмуж р", "і т", "ст ст", "а с"]).
rz_known(W) :- ( rz_trailing(W) -> true ; rz_leading(W) -> true ; rz_other(W) ).

% ---------------------------------------------------------------------------
% Tokenize
% ---------------------------------------------------------------------------

rz_token_punct(C) :- memberchk(C, "\\/!#$%&*+,.:;<=>?@^_`|~№…‑–—−-«“‘»”’\"„'()[]{}").
rz_web_stop(C) :- ( rz_space(C) -> true ; memberchk(C, "<>\"«»“”()[]{}") ).
rz_trailing_url_punct(C) :- memberchk(C, ".,;:!?").

tokenize(Text, Subs) :-
    mk_arr(Text, A),
    rz_atoms(A, 0, Atoms),
    (   Atoms = [atom(S0, E0, _)|_]
    ->  rz_tok_loop(Atoms, 1, A, S0, E0, Spans), maplist(rz_sub(Text, A), Spans, Subs)
    ;   Subs = []
    ).

rz_atoms(A, I, Atoms) :-
    A = arr(N, _),
    (   I >= N -> Atoms = []
    ;   at(A, I, C), rz_space(C) -> I1 is I + 1, rz_atoms(A, I1, Atoms)
    ;   rz_atom_at(A, I, Stop, Kind), Atoms = [atom(I, Stop, Kind)|As], rz_atoms(A, Stop, As)
    ).

rz_atom_at(A, I, Stop, Kind) :-
    (   ( rz_legal_stop(A, I, S) ; rz_web_stop_at(A, I, S) ) -> Stop = S, Kind = other
    ;   at(A, I, C), rz_uk(C) -> Kind = uk, rz_run_uk(A, I, Stop)
    ;   at(A, I, C), rz_latin(C) -> Kind = lat, rz_run(A, I, rz_latin, Stop)
    ;   at(A, I, C), rz_digit(C) -> Kind = int, rz_run(A, I, rz_digit, Stop)
    ;   at(A, I, C), Stop is I + 1, ( rz_token_punct(C) -> Kind = punct ; Kind = other )
    ).

rz_run(A, I, P, Stop) :- A = arr(N, _), ( I < N, at(A, I, C), call(P, C) -> I1 is I + 1, rz_run(A, I1, P, Stop) ; Stop = I ).
rz_run_uk(A, I, Stop) :-
    A = arr(N, _),
    (   I < N, at(A, I, C), ( rz_uk(C) -> true ; rz_inner_apostrophe(A, I) ) -> I1 is I + 1, rz_run_uk(A, I1, Stop) ; Stop = I ).
rz_inner_apostrophe(A, I) :-
    A = arr(N, _), I > 0, I + 1 < N, at(A, I, C), rz_uk_apostrophe(C),
    P is I - 1, at(A, P, PC), rz_uk(PC), Q is I + 1, at(A, Q, QC), rz_uk(QC).

rz_legal_stop(A, I, Stop) :-
    at(A, I, '№'), A = arr(N, _),
    J0 is I + 1, ( J0 < N, at(A, J0, ('-')) -> J1 is J0 + 1 ; J1 = J0 ),
    rz_run(A, J1, rz_legal_body, Stop), Stop > J1, _ = N.
rz_legal_body(C) :- ( rz_alpha(C) -> true ; rz_digit(C) -> true ; memberchk(C, "/-") ).

rz_web_stop_at(A, I, Stop) :-
    from(A, I, Rest),
    (   ( append("http://", _, Rest) ; append("https://", _, Rest) )
    ->  rz_run(A, I, rz_not_web_stop, J), rz_trim_url(A, I, J, Stop), Stop > I
    ;   at(A, I, C), ( C == ('@') ; C == ('#') )
    ->  I1 is I + 1, rz_run(A, I1, rz_handle_char, Stop), Stop > I1
    ;   at(A, I, C), ( rz_alpha(C) ; rz_digit(C) )
    ->  rz_email(A, I, I, false, false, J, SawAt, SawDot), rz_trim_url(A, I, J, Stop),
        SawAt == true, SawDot == true, Stop > I
    ).
rz_not_web_stop(C) :- \+ rz_web_stop(C).
rz_handle_char(C) :- ( rz_alpha(C) -> true ; rz_digit(C) -> true ; rz_word_mark(C) ).
rz_trim_url(A, I, J, Stop) :- ( J > I, P is J - 1, at(A, P, C), rz_trailing_url_punct(C) -> rz_trim_url(A, I, P, Stop) ; Stop = J ).
rz_email(A, I0, J, At0, Dot0, Stop, At, Dot) :-
    A = arr(N, _),
    (   J < N, at(A, J, C),
        (   ( rz_alpha(C) ; rz_digit(C) ; memberchk(C, "_-.") )
        ->  ( At0 == true, C == ('.') -> Dot1 = true ; Dot1 = Dot0 ), At1 = At0
        ;   C == ('@'), At0 == false, J > I0 -> At1 = true, Dot1 = Dot0
        )
    ->  J1 is J + 1, rz_email(A, I0, J1, At1, Dot1, Stop, At, Dot)
    ;   Stop = J, At = At0, Dot = Dot0
    ).

rz_tok_loop(Atoms, I, A, S, E, Spans) :-
    length(Atoms, NA),
    (   I >= NA -> Spans = [S-E]
    ;   nth0(I, Atoms, R1), P is I - 1, nth0(P, Atoms, L1), R1 = atom(RS, RE, _), L1 = atom(_, LE, _),
        (   LE =:= RS, ( I >= 2 -> P2 is I - 2, nth0(P2, Atoms, L2) ; L2 = none ),
            ( I + 1 < NA -> N1 is I + 1, nth0(N1, Atoms, R2) ; R2 = none ),
            slice(A, S, E, Buf), rz_token_join(A, L1, L2, R1, R2, Buf)
        ->  I1x is I + 1, rz_tok_loop(Atoms, I1x, A, S, RE, Spans)
        ;   Spans = [S-E|Sp1], I1 is I + 1, rz_tok_loop(Atoms, I1, A, RS, RE, Sp1)
        )
    ).

atom_text(A, atom(S, E, _), T) :- slice(A, S, E, T).
atom_kind(atom(_, _, K), K).

rz_around(A, D, Pred, L1, L2, R1, R2) :-
    (   L2 \== none, atom_text(A, L1, [D|_]) -> call(Pred, L2, R1)
    ;   R2 \== none, atom_text(A, R1, [D|_]) -> call(Pred, L1, R2)
    ).
rz_not_punct(L, R) :- atom_kind(L, KL), KL \== punct, atom_kind(R, KR), KR \== punct.
rz_both_int(L, R) :- atom_kind(L, int), atom_kind(R, int).

rz_token_join(A, L1, L2, R1, R2, Buf) :-
    (   member(D, "‑–—−-_"), rz_around(A, D, rz_not_punct, L1, L2, R1, R2) -> true
    ;   member(D, ".,/\\"), rz_around(A, D, rz_both_int, L1, L2, R1, R2) -> true
    ;   atom_kind(L1, punct), atom_kind(R1, punct),
        atom_text(A, L1, LT), atom_text(A, R1, RT),
        (   append(Buf, RT, BR), rz_smile_len(BR, Len), length(BR, Len) -> true
        ;   LT = [LC], RT = [RC], memberchk(LC, ".?!…"), memberchk(RC, ".?!…") -> true
        ;   LT == RT, ( LT == "-" ; LT == "*" )
        ) -> true
    ;   atom_kind(L1, other), atom_kind(R1, K), memberchk(K, [other, uk, lat]) -> true
    ;   atom_kind(L1, K), memberchk(K, [other, uk, lat]), atom_kind(R1, other) -> true
    ;   atom_kind(L1, int), atom_kind(R1, K2), memberchk(K2, [uk, lat]),
        atom_text(A, R1, RT2), rz_lower_text(RT2, RL), rz_known(RL) -> true
    ;   atom_text(A, R1, "!"), atom_text(A, L1, LT3), rz_lower_text(LT3, "yahoo")
    ).

rz_sub(Text, A, S-E, sub(BS, BE, T)) :- slice(A, S, E, T), rz_bytes(Text, S, BS), length(T, _), rz_utf8(T, BL), BE is BS + BL.
rz_bytes(Text, CI, B) :- length(P, CI), append(P, _, Text), rz_utf8(P, B).
rz_utf8(Cs, N) :- foldl(rz_u8, Cs, 0, N).
rz_u8(C, A0, A) :- char_code(C, X), ( X < 0x80 -> K = 1 ; X < 0x800 -> K = 2 ; X < 0x10000 -> K = 3 ; K = 4 ), A is A0 + K.

% ---------------------------------------------------------------------------
% Sentences
% ---------------------------------------------------------------------------

rz_delimiter(C) :- memberchk(C, ".?!…;\"„'»”’)]}").

split_sentences(Text, Subs) :-
    (   forall(member(C, Text), rz_space(C)) -> Subs = []
    ;   mk_arr(Text, A), rz_sent_loop(A, 0, 0, Spans), maplist(rz_trim_span(A), Spans, Trimmed),
        exclude(==(none), Trimmed, Kept), maplist(rz_sub(Text, A), Kept, Subs)
    ).

rz_sent_loop(A, CI, Cur, Spans) :-
    A = arr(N, _),
    (   CI >= N -> Spans = [Cur-N]
    ;   at(A, CI, C), from(A, CI, Rest),
        (   rz_smile_len(Rest, SL) -> Stop is CI + SL, Delim = true, DEI = Stop
        ;   Stop is CI + 1, ( rz_delimiter(C) -> Delim = true ; Delim = false ), DEI = Stop
        ),
        (   Delim == false -> CI1 is CI + 1, rz_sent_loop(A, CI1, Cur, Spans)
        ;   ( CI > 10 -> LS is CI - 10 ; LS = 0 ),
            ( DEI < N -> RS0 is min(DEI + 10, N), RStop = RS0 ; RStop = N ),
            slice(A, LS, CI, Left), slice(A, CI, Stop, Dl), slice(A, Stop, RStop, Right), slice(A, Cur, CI, Buf),
            (   rz_sent_join(Left, Dl, Right, Buf) -> rz_sent_loop(A, DEI, Cur, Spans)
            ;   Spans = [Cur-Stop|Sp1], rz_sent_loop(A, DEI, Stop, Sp1)
            )
        )
    ).

rz_trim_span(A, S-E, Out) :-
    rz_skip_fwd(A, S, E, S1), rz_skip_back(A, S1, E, E1), ( S1 < E1 -> Out = S1-E1 ; Out = none ).
rz_skip_fwd(A, I, E, J) :- ( I < E, at(A, I, C), rz_space(C) -> I1 is I + 1, rz_skip_fwd(A, I1, E, J) ; J = I ).
rz_skip_back(A, S, E, J) :- ( E > S, P is E - 1, at(A, P, C), rz_space(C) -> rz_skip_back(A, S, P, J) ; J = E ).

%  Token helpers over char lists
rz_first_token(T, Tok) :- rz_drop_space(T, [C|Cs]), rz_run_forward([C|Cs], Tok).
rz_drop_space([C|Cs], R) :- rz_space(C), !, rz_drop_space(Cs, R).
rz_drop_space(Cs, Cs).
rz_run_forward([C|Cs], Tok) :-
    (   rz_word_letter(C) -> rz_take([C|Cs], rz_word_letter, Tok)
    ;   rz_digit(C) -> rz_take([C|Cs], rz_digit, Tok)
    ;   Tok = [C]
    ).
rz_take([C|Cs], P, [C|T]) :- call(P, C), !, rz_take(Cs, P, T).
rz_take(_, _, []).

rz_first_word(T, W) :- append(_, [C|Rest], T), ( rz_word_letter(C) ; rz_digit(C) ), !, rz_run_forward([C|Rest], W).

rz_last_token(T, Tok) :- reverse(T, R), rz_drop_space(R, [C|Cs]), ( rz_word_letter(C) -> rz_take([C|Cs], rz_word_letter, RT), reverse(RT, Tok) ; rz_digit(C) -> rz_take([C|Cs], rz_digit, RT), reverse(RT, Tok) ; Tok = [C] ).

rz_tokens_in(T, Toks) :- rz_drop_space(T, T1), ( T1 == [] -> Toks = [] ; rz_run_forward(T1, Tok), length(Tok, L), length(P, L), append(P, R, T1), Toks = [Tok|Ts], rz_tokens_in(R, Ts) ).

rz_joiner(C) :- memberchk(C, "-./").
rz_last_compound(T, Tok) :-
    reverse(T, R), rz_drop_space(R, [C|Cs]), rz_word_cp(C),
    rz_lc_scan([C|Cs], RAll, Saw), Saw == true,
    reverse(RAll, All), rz_drop_joiners(All, Tok), Tok \== [].
rz_lc_scan([C|Cs], [C|R], Saw) :- rz_lc_rest(Cs, R, false, Saw).
rz_lc_rest([C|Cs], [C|R], S0, S) :- ( rz_word_cp(C) -> S1 = S0 ; rz_joiner(C) -> S1 = true ), !, rz_lc_rest(Cs, R, S1, S).
rz_lc_rest(_, [], S, S).
rz_drop_joiners([C|Cs], R) :- rz_joiner(C), !, rz_drop_joiners(Cs, R).
rz_drop_joiners(Cs, Cs).

rz_trailing_dot_abbrev(T, Tok) :-
    reverse(T, R), rz_drop_space(R, [('.')|R1]), rz_drop_space(R1, R2), rz_take(R2, rz_word_cp, RT), RT \== [], reverse(RT, Tok).

rz_left_pair(T, A2, B2) :-
    reverse(T, R), rz_drop_space(R, R1), rz_take(R1, rz_word_cp, RB), RB \== [], length(RB, LB), length(PB, LB), append(PB, R2, R1),
    rz_drop_space(R2, [('.')|R3]), rz_drop_space(R3, R4), rz_take(R4, rz_word_cp, RA), RA \== [],
    reverse(RA, A2), reverse(RB, B2).

rz_letter_bullet(T) :- rz_drop_space(T, [C, ')'|Rest]), rz_alpha(C), ( Rest == [] ; Rest = [S|_], rz_space(S) ), !.

rz_can_follow([]) :- !, fail.
rz_can_follow(T) :- ( forall(member(C, T), rz_digit(C)) -> true ; \+ forall(member(C, T), rz_alpha(C)) -> true ; rz_lower_alpha(T) ).
rz_roman(T) :- T \== [], forall(member(C, T), memberchk(C, "IVXLCDM")).
rz_article_right(T) :- T \== [], ( forall(member(C, T), rz_digit(C)) -> true ; rz_roman(T) ).
rz_bullet(T) :-
    T \== [],
    (   forall(member(C, T), rz_digit(C)) -> true
    ;   ( T == "." ; T == ")" ) -> true
    ;   rz_lower_text(T, L), contains("§абвгдеabcdef", L) -> true
    ;   forall(member(C, T), memberchk(C, "IVXML"))
    ).
rz_smile_prefix(T) :- rz_drop_space(T, T1), rz_smile_len(T1, _).

rz_current_line(Buf, Line) :- ( append(_, [C|Rest], Buf), memberchk(C, "\r\n"), \+ ( member(X, Rest), memberchk(X, "\r\n") ) -> Line = Rest ; Line = Buf ).
rz_heading(Line) :- rz_drop_hs(Line, L1), append("==", _, L1).
rz_drop_hs([C|Cs], R) :- ( C == ' ' ; C == '\t' ), !, rz_drop_hs(Cs, R).
rz_drop_hs(Cs, Cs).
rz_drop_ws4([C|Cs], R) :- memberchk(C, " \t\r\n"), !, rz_drop_ws4(Cs, R).
rz_drop_ws4(Cs, Cs).

%  rz_sent_join(+Left, +Delimiter, +Right, +Buffer): succeeds for Action::Join.
rz_sent_join(L, D, R, Buf) :-
    (   \+ ( rz_last_token(L, _), rz_first_token(R, _) ) -> true
    ;   rz_last_token(L, Left), rz_first_token(R, Right),
        rz_sj(L, D, R, Buf, Left, Right)
    ).

rz_sj(L, D, R, Buf, Left, Right) :-
    (   \+ ( R = [S|_], rz_space(S) ) -> true                                 % Join
    ;   rz_drop_ws4(R, AfterWs), length(AfterWs, LA), length(R, LR), LW is LR - LA, length(Lead, LW), append(Lead, _, R),
        rz_current_line(Buf, Line),
        (   rz_heading(Line), AfterWs \== [], append("==", _, AfterWs) -> true
        ;   ( memberchk('\n', Lead) ; memberchk('\r', Lead) ) -> fail          % Split
        ;   rz_letter_bullet(R) -> fail
        ;   rz_lower_alpha(Right) -> true
        ;   Right = [RC|_], \+ memberchk(RC, "\"„'"), ( rz_delimiter(RC) ; rz_smile_prefix(R) ) -> true
        ;   rz_sj_rest(L, D, R, Buf, Left, Right)
        )
    ).

rz_sj_rest(L, D, R, Buf, Left, Right) :-
    ( D = [DC|_] -> true ; DC = ' ' ),
    Right = [RC|_],
    ( rz_last_compound(L, LC0) -> true ; LC0 = Left ), rz_lower_text(LC0, LL),
    (   D == ".", rz_dot_join(L, LL, Left, Right) -> true
    ;   D == ".", rz_dot_split(L, LL) -> fail
    ;   ( D == "." ; D == ")" ), length(Buf, BL), rz_utf8(Buf, BB), BB =< 20, BL >= 0,
        rz_tokens_in(Buf, Toks), Toks \== [], forall(member(T, Toks), rz_bullet(T)) -> true
    ;   ( memberchk(DC, "»”’") ; memberchk(DC, "\"„'") ; memberchk(DC, ")]}") ),
        (   Left = [LC|_], \+ memberchk(LC, ".?!…") -> true
        ;   memberchk(DC, "\"„'"), last(L, X), rz_space(X) -> true
        ) -> true
    ;   memberchk(RC, "‑–—−-"), rz_first_word(R, FW), rz_lower_alpha(FW) -> true
    ;   fail
    ).

%  "м."/"с." after a number: split (a unit ending the sentence).
rz_dot_split(L, LL) :-
    ( LL == "м" ; LL == "с" ), rz_tokens_in(L, Toks), length(Toks, N), N >= 2,
    N2 is N - 2, nth0(N2, Toks, T), forall(member(C, T), rz_digit(C)).

rz_dot_join(L, LL, Left, Right) :-
    \+ rz_dot_split(L, LL),
    (   forall(member(C, Left), rz_digit(C)), forall(member(C2, Right), rz_digit(C2)) -> true
    ;   rz_trailing_dot_abbrev(L, Dot), rz_lower_text(Dot, DL), rz_known(DL), rz_can_follow(Right) -> true
    ;   rz_pair_decision(L, Right, D),
        (   D == join -> true
        ;   D == none, rz_single(LL, Right) -> true
        ;   ( rz_upper_one(Left) ; rz_initials(LL) ) -> true
        )
    ).

%  The pair check: join, skip_single (a known pair that cannot be followed), or none.
rz_pair_decision(L, Right, Decision) :-
    (   rz_left_pair(L, A, B)
    ->  rz_lower_text(A, AL), rz_lower_text(B, BL), append([AL, " ", BL], P),
        (   rz_leading_pair(P) -> Decision = join
        ;   rz_pair(P) -> ( rz_can_follow(Right) -> Decision = join ; Decision = skip_single )
        ;   Decision = none
        )
    ;   Decision = none
    ).

rz_single(LL, Right) :-
    (   ( LL == "ст" -> rz_article_right(Right) ; rz_leading(LL) ) -> true
    ;   rz_known(LL), rz_can_follow(Right) -> true
    ;   rz_lower_text(Right, RL), append([LL, " ", RL], P), rz_pair(P)
    ).
