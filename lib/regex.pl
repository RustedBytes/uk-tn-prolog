%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(regex, [ re_compile/3, re_match_at/4, re_sub/4, re_sub_flags/5, re_test/2,
                   re_test_i/2, re_find_all/3, m_cap/3, m_prefix/2, m_suffix/2,
                   m_before/2, m_whole/2, m_matched/2, m_span/4, re_find_all_flags/4 ]).
:- meta_predicate re_sub(+, +, 2, -), re_sub_flags(+, +, +, 2, -).
:- use_module(chars, [kv_get/2, kv_put/2, next_counter/2]).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  A small backtracking regex engine with ECMAScript semantics, the dialect the
    ukrainian-tn crate's patterns are written in:
      - \d \w \s \b are ASCII-only; (?i) folds ASCII letters only
      - groups (...), (?:...), (?=...), (?!...), (?<=...), (?<!...), (?i), (?-i:...)
      - quantifiers ? * + {m} {m,} {m,n}, lazy forms with a trailing ?
      - classes [...] with ranges and negation, backreferences \1..\9
    Matching is leftmost-first, like Rust's regex crate and std::regex.

    Positions are zippers z(Before, After): Before is the text to the left,
    reversed, so lookbehind and \b are cheap.

    re_sub(Pattern, Text, Callback, Out) mirrors the crate's sub_around():
    Callback is called as call(Callback, Match, Replacement), where Match
    gives access to groups (m_cap/3), the text since the previous match
    (m_prefix/2), the rest of the input (m_suffix/2) and everything before
    the match (m_before/2, reversed).
*/


% ---------------------------------------------------------------------------
% Compiling (cached)
% ---------------------------------------------------------------------------

%  re(AST, NGroups, CI, First, Req): First is what the first character of a
%  match must be (see first_set/3), or any; Req are literal strings every
%  match contains. Searching skips texts without Req and positions whose
%  character cannot start a match.
%  Compiled regexes are kept in a global key-value store (kv_get/kv_put:
%  nb_getval in SWI, bb_get in Scryer) under an atom made of the flags and
%  the pattern: a hashed lookup, and no copy of the term on every use.
re_compile(Pattern, Flags, Re) :-
    ( memberchk(i, Flags) -> F = 'i' ; F = 'r' ),
    atom_chars(Key, [('$'), 'r', 'e', F|Pattern]),
    (   kv_get(Key, R) -> Re = R
    ;   ( F == 'i' -> CI = true ; CI = false ),
        (   phrase(re_alt(AST0, 0, NGroups), Pattern) -> true
        ;   throw(error(regex_syntax(Pattern), _))
        ),
        re_optimize(AST0, AST),
        start_ci(AST, CI, CIs),
        (   AST = seq([bol|_]) -> First = bol
        ;   first_set(AST, CIs, First)
        ),
        required_literals(AST, CIs, Req),
        re_codegen(AST, CIs, Entry),
        ( First = fs(_, _) -> skip_codegen(First, Skip) ; Skip = First ),
        Re = re(Entry, NGroups, CI, Skip, Req),
        kv_put(Key, Re)
    ).


re_alt(AST, G0, G) -->
    re_seq(S, G0, G1),
    (   "|" -> re_alt(Rest, G1, G), { ( Rest = alt(Rs) -> AST = alt([S|Rs]) ; AST = alt([S, Rest]) ) }
    ;   { AST = S, G = G1 }
    ).

re_seq(seq(Items), G0, G) --> re_items(Items, G0, G).

re_items([I|Is], G0, G) --> re_quantified(I, G0, G1), !, re_items(Is, G1, G).
re_items([], G, G) --> [].

re_quantified(Q, G0, G) --> re_atom(A, G0, G), re_quant(A, Q).

re_quant(A, Q) -->
    (   "*" -> re_lazy(A, 0, inf, Q)
    ;   "+" -> re_lazy(A, 1, inf, Q)
    ;   "?" -> re_lazy(A, 0, 1, Q)
    ;   "{", re_int(Min), re_brace_max(Min, Max), "}" -> re_lazy(A, Min, Max, Q)
    ;   { Q = A }
    ).

re_brace_max(_, Max) --> ",", re_int(Max), !.
re_brace_max(_, inf) --> ",", !.
re_brace_max(M, M) --> [].

re_lazy(A, Min, Max, rep(A, Min, Max, lazy)) --> "?", !.
re_lazy(A, Min, Max, rep(A, Min, Max, greedy)) --> [].

re_int(N) --> re_digits(Ds), { Ds \== [], number_chars(N, Ds) }.
re_digits([D|Ds]) --> [D], { D @>= '0', D @=< '9' }, !, re_digits(Ds).
re_digits([]) --> [].

re_atom(_, _, _) --> [C], { memberchk(C, ")|*+?") }, !, { fail }.
re_atom(A, G0, G) --> "(?:", !, re_alt(A0, G0, G), ")", { A = A0 }.
re_atom(look(ahead, pos, A), G0, G) --> "(?=", !, re_alt(A, G0, G), ")".
re_atom(look(ahead, neg, A), G0, G) --> "(?!", !, re_alt(A, G0, G), ")".
re_atom(look(behind, pos, A), G0, G) --> "(?<=", !, re_alt(A, G0, G), ")".
re_atom(look(behind, neg, A), G0, G) --> "(?<!", !, re_alt(A, G0, G), ")".
re_atom(ci(false, A), G0, G) --> "(?-i:", !, re_alt(A, G0, G), ")".
re_atom(ci(true, A), G0, G) --> "(?i:", !, re_alt(A, G0, G), ")".
re_atom(set_ci, G, G) --> "(?i)", !.
re_atom(group(N, A), G0, G) --> "(", !, { N is G0 + 1 }, re_alt(A, N, G), ")".
re_atom(bol, G, G) --> "^", !.
re_atom(eol, G, G) --> "$", !.
re_atom(any, G, G) --> ".", !.
re_atom(class(Neg, Items), G, G) --> "[", !, re_class(Neg, Items).
re_atom(A, G, G) --> "\\", !, re_escape(A).
re_atom(char(C), G, G) --> [C].

re_escape(class(false, [range('0', '9')])) --> "d", !.
re_escape(class(true,  [range('0', '9')])) --> "D", !.
re_escape(class(false, Ws)) --> "w", !, { word_items(Ws) }.
re_escape(class(true,  Ws)) --> "W", !, { word_items(Ws) }.
re_escape(class(false, Ss)) --> "s", !, { space_items(Ss) }.
re_escape(class(true,  Ss)) --> "S", !, { space_items(Ss) }.
re_escape(wordb) --> "b", !.
re_escape(nwordb) --> "B", !.
re_escape(backref(N)) --> [D], { D @>= '1', D @=< '9', !, number_chars(N, [D]) }.
re_escape(char(C)) --> re_char_escape(C).

re_char_escape('\t') --> "t", !.
re_char_escape('\n') --> "n", !.
re_char_escape('\r') --> "r", !.
re_char_escape(C) --> "x", [A, B], !, { hex_code([A, B], X), char_code(C, X) }.
re_char_escape(C) --> "u{", re_hex(Hs), "}", !, { hex_code(Hs, X), char_code(C, X) }.
re_char_escape(C) --> "u", [A, B, D, E], !, { hex_code([A, B, D, E], X), char_code(C, X) }.
re_char_escape(C) --> [C].

re_hex([H|Hs]) --> [H], { hex_digit(H, _) }, !, re_hex(Hs).
re_hex([]) --> [].

hex_code(Hs, X) :- foldl(hex_acc, Hs, 0, X).
hex_acc(H, A0, A) :- hex_digit(H, V), A is A0*16 + V.
hex_digit(H, V) :-
    char_code(H, C),
    (   C >= 0'0, C =< 0'9 -> V is C - 0'0
    ;   C >= 0'a, C =< 0'f -> V is C - 0'a + 10
    ;   C >= 0'A, C =< 0'F -> V is C - 0'A + 10
    ).

word_items([range('0', '9'), range('A', 'Z'), range('a', 'z'), ch('_')]).
space_items([ch(' '), ch('\t'), ch('\n'), ch('\r'), ch('\v'), ch('\f')]).

re_class(Neg, Items) -->
    ( "^" -> { Neg = true } ; { Neg = false } ),
    ( "]" -> { Items = [ch(']')|Is] } ; { Items = Is } ),
    re_class_items(Is).

re_class_items([]) --> "]", !.
re_class_items(Items) --> "\\", !, re_class_escape(Items0), re_class_items(Rest), { append(Items0, Rest, Items) }.
re_class_items([range(A, B)|Is]) --> [A], "-", [B], { B \== ']' }, !, re_class_items(Is).
re_class_items([ch(C)|Is]) --> [C], re_class_items(Is).

re_class_escape([range('0', '9')]) --> "d", !.
re_class_escape([neg([range('0', '9')])]) --> "D", !.
re_class_escape([neg(Ws)]) --> "W", !, { word_items(Ws) }.
re_class_escape([neg(Ss)]) --> "S", !, { space_items(Ss) }.
re_class_escape(Ws) --> "w", !, { word_items(Ws) }.
re_class_escape(Ss) --> "s", !, { space_items(Ss) }.
re_class_escape([ch('\b')]) --> "b", !.
re_class_escape([range(C, D)]) --> re_char_escape(C), "-", re_class_end(D), !.
re_class_escape([ch(C)]) --> re_char_escape(C).

re_class_end(D) --> "\\", !, re_char_escape(D).
re_class_end(D) --> [D].

% ---------------------------------------------------------------------------
% Matching: each regex is compiled to Prolog clauses (re_codegen/3 below).
%   Entry(Z0, Z, Caps0, Caps): Caps is a list of N-(StartAfter-EndAfter)
% ---------------------------------------------------------------------------

%  Beyond the minimum, an iteration must consume input (no empty loops).
progress(Min, z(_, A0), z(_, A1)) :- ( Min > 0 -> true ; A0 \== A1 ).

dec(inf, inf) :- !.
dec(N, M) :- ( N > 0 -> M is N - 1 ; M = 0 ).

%  Lookbehind: some suffix of the text before Z matches P exactly up to Z.
re_behind(P, z(B, A), C0, C) :-
    back_positions(B, A, Z0),
    call(P, Z0, z(_, A1), C0, C), A1 == A.

back_positions(B, A, z(B, A)).
back_positions([X|B], A, Z) :- back_positions(B, [X|A], Z).

at_boundary(CI, z(B, A)) :-
    ( B = [P|_], re_word_ci(CI, P) -> W1 = true ; W1 = false ),
    ( A = [N|_], re_word_ci(CI, N) -> W2 = true ; W2 = false ),
    W1 \== W2.

re_word_ci(CI, C) :- ( re_word(C) -> true ; CI == true, ( C == '\x212a\' ; C == '\x17f\' ) ).

re_word(C) :- ( C @>= 'a', C @=< 'z' ; C @>= 'A', C @=< 'Z' ; C @>= '0', C @=< '9' ; C == '_' ), !.

char_eq(false, X, Y) :- !, X == Y.
%  Case-insensitive matching folds ASCII letters only (non-ASCII pattern
%  characters are matched exactly, as the crate's compile_i arranges), but on
%  the input side Rust's Unicode simple case folding also maps KELVIN SIGN to
%  k and LONG S to s.
char_eq(true, X, Y) :- ( X == Y -> true ; char_code(X, XC), XC < 128, ascii_fold(X, F), input_fold(Y, F) ).

ascii_fold(C, F) :- ( C @>= 'A', C @=< 'Z' -> char_code(C, X), Y is X + 32, char_code(F, Y) ; F = C ).
input_fold(C, F) :- ( C == '\x212a\' -> F = k ; C == '\x17f\' -> F = s ; ascii_fold(C, F) ).

in_class([I|Is], CI, Y) :- ( class_item(I, CI, Y) -> true ; in_class(Is, CI, Y) ).
class_item(ch(X), CI, Y) :- char_eq(CI, X, Y).
class_item(cif(F, Is), _, Y) :- in_class(Is, F, Y).
class_item(fs(FS), _, Y) :- first_ok(FS, Y).
class_item(nfs(FS), _, Y) :- \+ first_ok(FS, Y).
class_item(neg(Is), CI, Y) :- \+ in_class(Is, CI, Y).
class_item(range(L, H), CI, Y) :-
    (   Y @>= L, Y @=< H -> true
    ;   CI == true, input_fold(Y, F), ( F @>= L, F @=< H -> true ; ascii_upper(F, U), U @>= L, U @=< H )
    ).
ascii_upper(C, U) :- ( C @>= 'a', C @=< 'z' -> char_code(C, X), Y is X - 32, char_code(U, Y) ; U = C ).

match_lit([], _, Z, Z).
match_lit([X|Xs], CI, z(B, [Y|A]), Z) :- char_eq(CI, X, Y), match_lit(Xs, CI, z([Y|B], A), Z).

cap_text(S, E, []) :- S == E, !.
cap_text([C|S], E, [C|T]) :- cap_text(S, E, T).

% ---------------------------------------------------------------------------
% Running
% ---------------------------------------------------------------------------

%  re_match_at(+Re, +Zipper, -EndZipper, -Caps): a match starting exactly here.
re_match_at(re(E, _, _, _, _), Z0, Z, Caps) :-
    once(call(E, Z0, Z, [], Caps)).

start_ci(seq([set_ci|_]), _, true) :- !.
start_ci(_, CI, CI).

re_test(Pattern, Text) :- re_compile(Pattern, [], Re), may_match(Re, Text), re_search(Re, z([], Text), _, _, _).
re_test_i(Pattern, Text) :- re_compile(Pattern, [i], Re), may_match(Re, Text), re_search(Re, z([], Text), _, _, _).

%  Every match contains these literal strings: if one is missing from the
%  text, there is no match and no need to search.
may_match(re(_, _, _, _, Req), Text) :- \+ ( member(L, Req), \+ contains_lit(Text, L) ).

contains_lit(Cs, [S|Ss]) :- contains_lit_(Cs, S, Ss).
contains_lit_([C|Cs], S, Ss) :- ( C == S, lit_prefix(Ss, Cs) -> true ; contains_lit_(Cs, S, Ss) ).
lit_prefix([], _).
lit_prefix([X|Xs], [Y|Ys]) :- X == Y, lit_prefix(Xs, Ys).

re_search(re(E, _, _, First, _), Z0, Zs, Ze, Caps) :-
    (   First == any -> search_any(E, Z0, Zs, Ze, Caps)
    ;   First == bol -> Z0 = z([], _), once(call(E, Z0, Ze, [], Caps)), Zs = Z0
    ;   search_first(First, E, Z0, Zs, Ze, Caps)
    ).

search_any(E, Z0, Zs, Ze, Caps) :-
    (   once(call(E, Z0, Ze0, [], Caps0)) -> Zs = Z0, Ze = Ze0, Caps = Caps0
    ;   Z0 = z(B, [C|A]), search_any(E, z([C|B], A), Zs, Ze, Caps)
    ).

%  Only where the next character can start a match.
search_first(skip(SP), E, z(B, A), Zs, Ze, Caps) :-
    call(SP, A, B, B1, A1),
    (   once(call(E, z(B1, A1), Ze0, [], Caps0)) -> Zs = z(B1, A1), Ze = Ze0, Caps = Caps0
    ;   A1 = [C|A2], search_first(skip(SP), E, z([C|B1], A2), Zs, Ze, Caps)
    ).

%  skip(SP): SP(After, Before, Before1, After1) moves to the next position
%  whose character can start a match, with the set test compiled in.
skip_codegen(First, skip(SP)) :-
    new_pred(SP),
    fs_goal(First, Y, T),
    H =.. [SP, L, B, B1, A1],
    R =.. [SP, A, [Y|B], B1, A1],
    %  A1 is the input list itself, not a rebuilt [Y|A]: Scryer 0.10 then
    %  fails to unify the rebuilt cell's string tail with a literal run.
    assertz((H :- L = [Y|A], ( T -> B1 = B, A1 = L ; R ))).

% ---------------------------------------------------------------------------
% First sets: what the first consumed character of a match can be.
%   first_set(+Node, +CI, -First): First = any, or fs(Table, Others): the
%   characters (dig/lst/tab, case variants included) plus class items that
%   are not single characters (ranges, negations).
% ---------------------------------------------------------------------------

first_set(Node, CI, First) :-
    (   first(Node, CI, F, Nullable), Nullable == false, F \== any -> compile_first(F, First)
    ;   First = any
    ).

fs_has(dig(Extra), Y) :- ( Y @>= '0', Y @=< '9' -> true ; memberchk(Y, Extra) ).
fs_has(lst(Set), Y) :- memberchk(Y, Set).
fs_has(tab(P), Y) :- G =.. [P, Y], call(G).

%  Bigger sets are stored as facts of a predicate of their own, P(Char),
%  so that the compiled regex stays small (Scryer copies it on every use,
%  and cannot assert very large terms) and a test is one indexed call.
new_id(Id) :- next_counter(re_next_id, Id).

compile_first(Items, fs(Table, Others)) :-
    flat_first(Items, false, Cs, Others0),
    sort(Others0, Others),
    sort(Cs, Set),
    (   Set == [] -> Table = none
    ;   Digits = ['0','1','2','3','4','5','6','7','8','9'],
        subtract_sorted(Set, Digits, Extra), length(Set, SL), length(Extra, EL),
        SL - EL =:= 10, EL =< 8
    ->  Table = dig(Extra)                         % \d and a few more
    ;   length(Set, SL), SL =< 8 -> Table = lst(Set)
    ;   new_pred(P), Table = tab(P),                % P(Char) facts, indexed on Char
        forall(member(C, Set), ( H =.. [P, C], assertz(H) )),
        assertz(re_fs_chars(P, Set))
    ).
:- dynamic(re_fs_chars/2).       % SetPred, Chars

%  The same classes ([0-9], [А-Яа-яЄєІіЇїҐґ], ...) recur in many patterns:
%  their sets are computed once (cf_memo(Length*2 + CI, Items, Set)).
:- dynamic(cf_memo/3).
class_fs(CI, Items, FS) :-
    length(Items, N), ( CI == true -> K is N*2 + 1 ; K is N*2 ),
    (   cf_memo(K, Items, FS0) -> FS = FS0
    ;   compile_first([cif(CI, Items)], FS), assertz(cf_memo(K, Items, FS))
    ).

subtract_sorted(Xs, Ys, Zs) :- findall(X, ( member(X, Xs), \+ memberchk(X, Ys) ), Zs).

flat_first([], _, [], []).
flat_first([I|Is], F, Cs, Os) :-
    flat_item(I, F, Cs1, Os1), flat_first(Is, F, Cs2, Os2),
    append(Cs1, Cs2, Cs), append(Os1, Os2, Os).

flat_item(cif(F, Is), _, Cs, Os) :- !, flat_first(Is, F, Cs, Os).
flat_item(ch(X), F, Cs, []) :- !, ch_variants(F, X, Cs).
flat_item(fs(fs(T, Os)), _, Cs, Os) :- !,
    (   T == none -> Cs = []
    ;   T = dig(E) -> append(['0','1','2','3','4','5','6','7','8','9'], E, Cs)
    ;   T = lst(Cs) -> true
    ;   T = tab(P) -> re_fs_chars(P, Cs)
    ).
flat_item(range(L, H), F, Cs, []) :-                      % small ranges become sets
    char_code(L, LC), char_code(H, HC), HC - LC =< 400, !,
    findall(C, ( between(LC, HC, X), char_code(X0, X), ch_variants(F, X0, Vs), member(C, Vs) ), Cs0),
    (   F == true -> findall(V, ( member(C, Cs0), range_fold_variant(C, V) ), Extra), append(Cs0, Extra, Cs)
    ;   Cs = Cs0
    ).
flat_item(I, F, [], [cif(F, [I])]).

%  Case-insensitive ranges also accept input that folds into them.
range_fold_variant(C, V) :- C == k, V = '\x212a\'.
range_fold_variant(C, V) :- C == s, V = '\x17f\'.

%  The input characters char_eq(F, X, _) accepts.
ch_variants(false, X, [X]).
ch_variants(true, X, Cs) :-
    char_code(X, XC),
    (   XC < 128
    ->  ascii_fold(X, L), ascii_upper(L, U),
        ( L == k -> K = ['\x212a\'] ; L == s -> K = ['\x17f\'] ; K = [] ),
        Cs = [X, L, U|K]
    ;   Cs = [X]
    ).

first_ok(fs(T, Others), Y) :-
    (   fs_has(T, Y) -> true
    ;   Others \== [], in_class(Others, false, Y)
    ).

%  first(+Node, +CI, -Items|any, -Nullable)
first(char(X), CI, [cif(CI, [ch(X)])], false).
first(any, _, [neg([ch('\n'), ch('\r')])], false).
first(class(false, Is), CI, [cif(CI, Is)], false).
first(cls(false, FF, FT), CI, [fs(F)], false) :- ( CI == true -> F = FT ; F = FF ).
first(cls(true, FF, FT), CI, [nfs(F)], false) :- ( CI == true -> F = FT ; F = FF ).
first(class(true, Is), CI, [cif(CI, [neg(Is)])], false).
first(group(_, N), CI, F, E) :- first(N, CI, F, E).
first(ci(Flag, N), _, F, E) :- first(N, Flag, F, E).
first(rep(N, Min, _, _), CI, F, E) :- first(N, CI, F, E0), ( Min =:= 0 -> E = true ; E = E0 ).
first(backref(_), _, any, true).
first(alt(As), CI, F, E) :- first_alt(As, CI, F, E).
first(galt(Id), CI, F, E) :- findall(A, re_galt_br(Id, A), As), first_alt(As, CI, F, E).
first(seq(Is), CI, F, E) :- first_seq(Is, CI, F, E).
first(look(_, _, _), _, [], true).
first(wordb, _, [], true).
first(nwordb, _, [], true).
first(bol, _, [], true).
first(eol, _, [], true).
first(set_ci, _, [], true).

first_alt([], _, [], false).
first_alt([A|As], CI, F, E) :-
    first(A, CI, F1, E1), first_alt(As, CI, F2, E2),
    union_first(F1, F2, F), ( ( E1 == true ; E2 == true ) -> E = true ; E = false ).

first_seq([], _, [], true).
first_seq([set_ci|Is], _, F, E) :- !, first_seq(Is, true, F, E).
first_seq([I|Is], CI, F, E) :-
    first(I, CI, F1, E1),
    (   E1 == true -> first_seq(Is, CI, F2, E), union_first(F1, F2, F)
    ;   F = F1, E = false
    ).

union_first(any, _, any) :- !.
union_first(_, any, any) :- !.
union_first(A, B, C) :- append(A, B, C).

% ---------------------------------------------------------------------------
% Code generation: the optimized AST becomes clauses of fresh predicates
% ('$rx<N>'), so matching runs as compiled Prolog instead of walking the AST.
% The case flag is known at compile time everywhere ((?i), (?-i:...) and
% set_ci are static), so character tests are specialized for it.
%   Node goal: cg(Node, CI, Z0, Z, C0, C, Goal)
% Alternations, repetitions, lookbehinds and big-alternation branches get
% their own predicates; everything else is inlined in the parent clause.
% ---------------------------------------------------------------------------

re_codegen(AST, CI, Entry) :-
    new_pred(Entry),
    cg(AST, CI, Z0, Z, C0, C, G),
    H =.. [Entry, Z0, Z, C0, C],
    assertz((H :- G)).

new_pred(Name) :-
    new_id(Id), number_chars(Id, Ds), atom_chars(Name, ['$', r, x|Ds]).

%  A node as a predicate of its own: Name(Z0, Z, C0, C).
cg_pred(Node, CI, Name) :-
    new_pred(Name),
    cg(Node, CI, Z0, Z, C0, C, G),
    H =.. [Name, Z0, Z, C0, C],
    assertz((H :- G)).

cg(seq(Items), CI, Z0, Z, C0, C, G) :- !, cg_seq(Items, CI, Z0, Z, C0, C, G).
cg(char(X), CI, Z0, Z, C0, C, G) :- !, cg_seq([char(X)], CI, Z0, Z, C0, C, G).
cg(any, _, Z0, Z, C0, C, G) :- !,
    G = ( Z0 = z(B, [Y|A]), Y \== '\n', Y \== '\r', Z = z([Y|B], A), C = C0 ).
cg(cls(Neg, FF, FT), CI, Z0, Z, C0, C, G) :- !,
    ( CI == true -> F = FT ; F = FF ),
    fs_goal(F, Y, T),
    ( Neg == true -> T1 = (\+ T) ; T1 = T ),
    G = ( Z0 = z(B, [Y|A]), T1, Z = z([Y|B], A), C = C0 ).
cg(class(Neg, Items), CI, Z0, Z, C0, C, G) :- !,
    ( Neg == true -> T = (\+ in_class(Items, CI, Y)) ; T = in_class(Items, CI, Y) ),
    G = ( Z0 = z(B, [Y|A]), T, Z = z([Y|B], A), C = C0 ).
cg(group(N, Node), CI, Z0, Z, C0, C, G) :- !,
    cg(Node, CI, Z0, Z, C0, C1, GN),
    G = ( Z0 = z(_, S), GN, Z = z(_, E), C = [N-(S-E)|C1] ).
cg(alt(As), CI, Z0, Z, C0, C, G) :- !,
    new_pred(P),
    forall(member(A, As),
           ( cg(A, CI, Z0b, Zb, C0b, Cb, GA), H =.. [P, Z0b, Zb, C0b, Cb], assertz((H :- GA)) )),
    G =.. [P, Z0, Z, C0, C].
cg(galt(Id), CI, Z0, Z, C0, C, G) :- !,
    re_galt_disp(Id, CI, KP, Open),
    new_pred(PB),
    forall(re_galt_b2(Id, I, A, FF, FT),
           ( ( CI == true -> F = FT ; F = FF ),
             cg(A, CI, Z0b, Zb, C0b, Cb, GA),
             (   ( closed_fs(F) ; F == any ) -> Body = GA
             ;   fs_goal(F, Y1, TF), Body = ( Z0b = z(_, [Y1|_]), TF, GA )
             ),
             H =.. [PB, I, Z0b, Zb, C0b, Cb], assertz((H :- Body)) )),
    Call =.. [PB, I, Z0, Z, C0, C],
    Look =.. [KP, Y, Is0],
    G = ( Z0 = z(_, After),
          (   After = [Y|_], Look -> Is = Is0
          ;   Is = Open
          ),
          member(I, Is), Call ).
cg(look(ahead, pos, Node), CI, Z0, Z, C0, C, G) :- !,
    cg(Node, CI, Z0, _, C0, C, GN), G = ( once(GN), Z = Z0 ).
cg(look(ahead, neg, Node), CI, Z0, Z, C0, C, G) :- !,
    cg(Node, CI, Z0, _, C0, _, GN), G = ( \+ GN, Z = Z0, C = C0 ).
cg(look(behind, pos, Node), CI, Z0, Z, C0, C, G) :- !,
    cg_pred(Node, CI, P), G = ( once(re_behind(P, Z0, C0, C)), Z = Z0 ).
cg(look(behind, neg, Node), CI, Z0, Z, C0, C, G) :- !,
    cg_pred(Node, CI, P), G = ( \+ re_behind(P, Z0, C0, _), Z = Z0, C = C0 ).
cg(ci(Flag, Node), _, Z0, Z, C0, C, G) :- !, cg(Node, Flag, Z0, Z, C0, C, G).
cg(set_ci, _, Z0, Z, C0, C, (Z = Z0, C = C0)) :- !.
cg(bol, _, Z0, Z, C0, C, G) :- !, G = ( Z0 = z(B, _), B == [], Z = Z0, C = C0 ).
cg(eol, _, Z0, Z, C0, C, G) :- !, G = ( Z0 = z(_, A), A == [], Z = Z0, C = C0 ).
cg(wordb, CI, Z0, Z, C0, C, G) :- !, G = ( at_boundary(CI, Z0), Z = Z0, C = C0 ).
cg(nwordb, CI, Z0, Z, C0, C, G) :- !, G = ( \+ at_boundary(CI, Z0), Z = Z0, C = C0 ).
cg(backref(N), CI, Z0, Z, C0, C, G) :- !,
    G = ( ( memberchk(N-(S-E), C0) -> cap_text(S, E, T) ; T = [] ), match_lit(T, CI, Z0, Z), C = C0 ).
cg(rep(Node, Min, Max, Mode), CI, Z0, Z, C0, C, G) :- !,
    cg_pred(Node, CI, PN), new_pred(R),
    NG =.. [PN, Zr0, Zr1, Cr0, Cr1],
    RG =.. [R, Min1, Max1, Zr1, Zr, Cr1, Cr],
    Step = ( Max0 \== 0, NG, progress(Min0, Zr0, Zr1), dec(Min0, Min1), dec(Max0, Max1), RG ),
    Stop = ( Min0 =:= 0, Zr = Zr0, Cr = Cr0 ),
    ( Mode == greedy -> Body = ( Step ; Stop ) ; Body = ( Stop ; Step ) ),
    H =.. [R, Min0, Max0, Zr0, Zr, Cr0, Cr],
    assertz((H :- Body)),
    G =.. [R, Min, Max, Z0, Z, C0, C].

%  A sequence: runs of plain characters become one unification with a list
%  prefix; set_ci turns case-insensitivity on for the rest.
cg_seq([], _, Z0, Z, C0, C, (Z = Z0, C = C0)).
cg_seq([set_ci|Is], _, Z0, Z, C0, C, G) :- !, cg_seq(Is, true, Z0, Z, C0, C, G).
cg_seq([char(X)|Is], CI, Z0, Z, C0, C, G) :- lit_char(CI, X), !,
    take_lits(Is, CI, Xs, Rest),
    Lits = [X|Xs], reverse(Lits, RevLits),
    append(Lits, A, After), append(RevLits, B, Before),
    G0 = ( Z0 = z(B, After), Z1 = z(Before, A) ),
    cg_seq(Rest, CI, Z1, Z, C0, C, G1),
    G = ( G0, G1 ).
cg_seq([char(X)|Is], true, Z0, Z, C0, C, G) :- !,           % ASCII letter under (?i)
    ch_variants(true, X, Vs0), sort(Vs0, Vs),
    G0 = ( Z0 = z(B, [Y|A]), memberchk(Y, Vs), Z1 = z([Y|B], A) ),
    cg_seq(Is, true, Z1, Z, C0, C, G1),
    G = ( G0, G1 ).
cg_seq([I|Is], CI, Z0, Z, C0, C, G) :-
    cg(I, CI, Z0, Z1, C0, C1, G0),
    cg_seq(Is, CI, Z1, Z, C1, C, G1),
    G = ( G0, G1 ).

lit_char(false, _) :- !.
lit_char(true, X) :- fold_safe(true, X).

take_lits([char(X)|Is], CI, [X|Xs], Rest) :- lit_char(CI, X), !, take_lits(Is, CI, Xs, Rest).
take_lits(Rest, _, [], Rest).

%  fs_goal(+FirstSet, ?Y, -Goal): the membership test, inlined.
fs_goal(fs(T, Os), Y, G) :-
    fs_table_goal(T, Y, GT),
    (   Os == [] -> G = GT
    ;   class_goal(Os, false, Y, GO),
        ( GT == fail -> G = GO ; G = ( GT -> true ; GO ) )
    ).

%  class_goal(+Items, +CI, ?Y, -Goal): in_class(Items, CI, Y) as inline code.
class_goal([], _, _, fail).
class_goal([I|Is], CI, Y, G) :-
    item_goal(I, CI, Y, G1), class_goal(Is, CI, Y, G2),
    ( G2 == fail -> G = G1 ; G = ( G1 -> true ; G2 ) ).

item_goal(ch(X), false, Y, Y == X) :- !.
item_goal(ch(X), true, Y, G) :- !,
    ( fold_safe(true, X) -> G = (Y == X) ; ch_variants(true, X, Vs0), sort(Vs0, Vs), G = memberchk(Y, Vs) ).
item_goal(range(L, H), false, Y, ( Y @>= L, Y @=< H )) :- !.
item_goal(range(L, H), true, Y, class_item(range(L, H), true, Y)) :- !.
item_goal(neg(Is), CI, Y, \+ G) :- !, class_goal(Is, CI, Y, G).
item_goal(cif(F, Is), _, Y, G) :- !, class_goal(Is, F, Y, G).
item_goal(fs(FS), _, Y, G) :- !, fs_goal(FS, Y, G).
item_goal(nfs(FS), _, Y, \+ G) :- !, fs_goal(FS, Y, G).
fs_table_goal(none, _, fail).
fs_table_goal(dig(E), Y, G) :-
    ( E == [] -> G = ( Y @>= '0', Y @=< '9' ) ; G = ( Y @>= '0', Y @=< '9' -> true ; memberchk(Y, E) ) ).
fs_table_goal(lst([C]), Y, Y == C) :- !.
fs_table_goal(lst(S), Y, memberchk(Y, S)).
fs_table_goal(tab(P), Y, G) :- G =.. [P, Y].

% ---------------------------------------------------------------------------
% Required literals: runs of plain characters that every match contains
% (outside alternations and optional parts). Under (?i) only characters that
% case folding cannot change count: anything but ASCII letters (and the two
% characters that fold to them).
% ---------------------------------------------------------------------------

required_literals(AST, CI, Req) :-
    req(AST, CI, Runs0),
    findall(R, ( member(R, Runs0), R = [_|_] ), Runs),
    sort_by_length_desc(Runs, Sorted),
    ( Sorted = [A, B|_] -> Req = [A, B] ; Req = Sorted ).

sort_by_length_desc(Ls, Sorted) :-
    findall(K-L, ( member(L, Ls), length(L, N), K is -N ), KLs), keysort(KLs, S),
    findall(L, member(_-L, S), Sorted).

%  req(+Node, +CI, -Runs): literal runs; a run is cut wherever the node is
%  not a plain character.
req(seq(Is), CI, Runs) :- !, req_items(Is, CI, [], Runs).
req(group(_, A), CI, Runs) :- !, req(A, CI, Runs).
req(ci(F, A), _, Runs) :- !, req(A, F, Runs).
req(rep(A, Min, _, _), CI, Runs) :- Min >= 1, !, req(A, CI, Runs0), cut_runs(Runs0, Runs).
req(char(X), CI, [[X]]) :- fold_safe(CI, X), !.
req(_, _, []).

cut_runs(Runs, Runs).

req_items([], _, Cur, Runs) :- flush(Cur, Runs).
req_items([set_ci|Is], _, Cur, Runs) :- !, flush(Cur, R1), req_items(Is, true, [], R2), append(R1, R2, Runs).
req_items([char(X)|Is], CI, Cur, Runs) :- fold_safe(CI, X), !, req_items(Is, CI, [X|Cur], Runs).
req_items([I|Is], CI, Cur, Runs) :-
    flush(Cur, R1), req(I, CI, R2), req_items(Is, CI, [], R3), append([R1, R2, R3], Runs).

flush([], []) :- !.
flush(Cur, [Run]) :- reverse(Cur, Run).

fold_safe(false, _) :- !.
fold_safe(true, X) :- \+ ( X @>= 'a', X @=< 'z' ), \+ ( X @>= 'A', X @=< 'Z' ),
    X \== '\x212a\', X \== '\x17f\'.

% ---------------------------------------------------------------------------
% Alternations with many branches: each branch is tried only if the next
% character can start it (branch order, and so leftmost-first, is kept).
% ---------------------------------------------------------------------------

re_optimize(alt(As0), Out) :- !,
    maplist(re_optimize, As0, As),
    length(As, N),
    (   N >= 6
    ->  new_id(Id),
        findall(I-A, nth1(I, As, A), IAs),
        forall(member(_-A, IAs), assertz(re_galt_br(Id, A))),
        findall(I-br(A, FF, FT), ( member(I-A, IAs), first_set(A, false, FF), first_set(A, true, FT) ), IBs),
        forall(member(I-br(A, FF, FT), IBs), assertz(re_galt_b2(Id, I, A, FF, FT))),
        galt_index(Id, false, IBs), galt_index(Id, true, IBs),
        Out = galt(Id)
    ;   Out = alt(As)
    ).


re_optimize(seq(Is0), seq(Is)) :- !, maplist(re_optimize, Is0, Is).
re_optimize(group(N, A0), group(N, A)) :- !, re_optimize(A0, A).
re_optimize(rep(A0, Mi, Ma, M), rep(A, Mi, Ma, M)) :- !, re_optimize(A0, A).
re_optimize(look(D, P, A0), look(D, P, A)) :- !, re_optimize(A0, A).
re_optimize(ci(F, A0), ci(F, A)) :- !, re_optimize(A0, A).
re_optimize(class(Neg, Items), cls(Neg, FF, FT)) :- !,     % classes as fs/2 sets
    class_fs(false, Items, FF), class_fs(true, Items, FT).
re_optimize(N, N).



%  Dispatch for a big alternation galt(Id), per case mode: a predicate
%  KP(Char, Branches) lists, in order, the branches that can start with that
%  character and those whose first set is open (ranges, negations, nullable);
%  re_galt_disp(Id, CI, KP, Open) names it and keeps the open ones, for any
%  other character and the end of the text. Branch I of galt Id is
%  re_galt_b2(Id, I, Node, FirstSet, FirstSetCI). All small facts with
%  indexed first arguments, cheap to copy.
:- dynamic(re_galt_br/2).
:- dynamic(re_galt_b2/5).
:- dynamic(re_galt_disp/4).    % Id, CI, DispatchPred(Char, Branches), OpenBranches
galt_index(Id, CI, IBs) :-
    findall(I, ( member(I-B, IBs), galt_f(CI, B, F), \+ closed_fs(F) ), Open),
    new_pred(KP),
    assertz(re_galt_disp(Id, CI, KP, Open)),
    findall(C-I, ( member(I-B, IBs), galt_f(CI, B, F), closed_fs(F), fs_chars(F, Cs), member(C, Cs) ), CIs0),
    msort(CIs0, CIs),
    galt_store(KP, CIs, Open).

galt_f(false, br(_, FF, _), FF).
galt_f(true, br(_, _, FT), FT).

galt_store(_, [], _).
galt_store(G, [C-I|Rest], Open) :-
    same_char(C, Rest, Is, Rest1),
    append([I|Is], Open, All0), msort(All0, All1), dedup_sorted(All1, All),
    H =.. [G, C, All], assertz(H),
    galt_store(G, Rest1, Open).

closed_fs(fs(T, [])) :- T \== none.
fs_chars(fs(T, _), Cs) :- flat_item(fs(fs(T, [])), false, Cs, _).

same_char(C, [C1-IB|T], [IB|IBs], R) :- C1 == C, !, same_char(C, T, IBs, R).
same_char(_, R, [], R).
dedup_sorted([], []).
dedup_sorted([X], [X]) :- !.
dedup_sorted([X, Y|T], Out) :- ( X == Y -> dedup_sorted([Y|T], Out) ; Out = [X|Out1], dedup_sorted([Y|T], Out1) ).

%  re_sub(+Pattern, +Text, :Callback, -Out)   (re_sub_flags/5 takes [i] etc.)
re_sub(Pattern, Text, Cb, Out) :- re_sub_flags(Pattern, [], Text, Cb, Out).

re_sub_flags(Pattern, Flags, Text, Cb, Out) :-
    re_compile(Pattern, Flags, Re),
    (   may_match(Re, Text) -> sub_loop(Re, Cb, z([], Text), Text, Out)
    ;   Out = Text
    ).

%  Last = start of the text not yet copied (after the previous match).
sub_loop(Re, Cb, Z0, Last, Out) :-
    (   re_search(Re, Z0, Zs, Ze, Caps)
    ->  Zs = z(Bs, As), Ze = z(_, Ae),
        cap_text(Last, As, Prefix),
        M = match([0-(As-Ae)|Caps], Prefix, Ae, Bs),
        call(Cb, M, Rep),
        append(Prefix, Rest0, Out),
        append(Rep, Rest1, Rest0),
        (   As == Ae                                % empty match: step one char
        ->  (   Ae = [C|T]
            ->  Rest1 = [C|Rest2], Ze = z(Be, _), sub_loop(Re, Cb, z([C|Be], T), T, Rest2)
            ;   Rest1 = []
            )
        ;   sub_loop(Re, Cb, Ze, Ae, Rest1)
        )
    ;   Out = Last
    ).

re_find_all(Pattern, Text, Ms) :- re_find_all_flags(Pattern, [], Text, Ms).
re_find_all_flags(Pattern, Flags, Text, Ms) :-
    re_compile(Pattern, Flags, Re),
    (   may_match(Re, Text) -> find_loop(Re, z([], Text), Text, Ms)
    ;   Ms = []
    ).
find_loop(Re, Z0, Last, Ms) :-
    (   re_search(Re, Z0, Zs, Ze, Caps)
    ->  Zs = z(Bs, As), Ze = z(_, Ae),
        cap_text(Last, As, Prefix),
        Ms = [match([0-(As-Ae)|Caps], Prefix, Ae, Bs)|Ms1],
        (   As == Ae -> ( Ae = [C|T] -> Ze = z(Be, _), find_loop(Re, z([C|Be], T), T, Ms1) ; Ms1 = [] )
        ;   find_loop(Re, Ze, Ae, Ms1)
        )
    ;   Ms = []
    ).

% ---------------------------------------------------------------------------
% Match accessors
% ---------------------------------------------------------------------------

m_cap(match(Caps, _, _, _), N, T) :-
    (   memberchk(N-(S-E), Caps) -> cap_text(S, E, T) ; T = [] ).
m_matched(match(Caps, _, _, _), N) :- memberchk(N-_, Caps).

%  m_span(+Match, +Group, -Start, -End): character offsets in the whole text.
m_span(match(Caps, _, _, Before), N, Start, End) :-
    memberchk(0-(A0-_), Caps), memberchk(N-(S-E), Caps),
    length(Before, B), length(A0, LA), length(S, LS), length(E, LE),
    Start is B + LA - LS, End is B + LA - LE.
m_whole(M, T) :- m_cap(M, 0, T).
m_prefix(match(_, P, _, _), P).
m_suffix(match(_, _, S, _), S).
m_before(match(_, _, _, B), B).
