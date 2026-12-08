%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(chars, [
    digit/1, uk_letter/1, upper_uk/1, latin/1, latin_upper/1, letter/1, word_char/1,
    space_char/1, lower_char/2, upper_char/2, lower/2, capitalize/2,
    digits//1, digits_n//2, digit//1, opt_spaces//0, spaces//0, sp//0,
    lit//1, lit_ci//1, ahead//1, not_ahead//1, eos//0, word_end//0,
    letters//1, any_of//2, rest//1,
    prev_char/2, prev_is_word/1, prev_not_word/1,
    chars_number/2, split_on/3, join_with/3, trim/2, strip_prefix/3,
    starts_with/2, ends_with/2, contains/2, replace_all/4, collapse_spaces/2,
    has_digit/1, has_latin/1, kv_get/2, kv_put/2, next_counter/2
]).
:- set_prolog_flag(double_quotes, chars).
%  A global key-value store for compiled data (the Rust loader defines the
%  same two predicates with Scryer's bb_get/bb_put).
kv_put(K, V) :- nb_setval(K, V).
kv_get(K, V) :- nb_current(K, V).
%  next_counter(+Key, -N): 1, 2, 3, ... atomically across threads.
next_counter(K, N) :- flag(K, N0, N0 + 1), N is N0 + 1.
%% END SWI HEADER
/*  Character classes and small DCG helpers shared by the passes.
    Everything works on lists of chars and runs on SWI and Scryer. */

digit(C) :- C @>= '0', C @=< '9'.

uk_letter(C) :-
    char_code(C, X),
    (   X >= 0x430, X =< 0x44F -> true          % а..я
    ;   X >= 0x410, X =< 0x42F -> true          % А..Я
    ;   memberchk(X, [0x454, 0x456, 0x457, 0x491, 0x404, 0x406, 0x407, 0x490, 0x27])
    ).                                           % є і ї ґ Є І Ї Ґ '

upper_uk(C) :-
    char_code(C, X),
    ( X >= 0x410, X =< 0x42F -> true ; memberchk(X, [0x404, 0x406, 0x407, 0x490]) ).

latin(C) :- ( C @>= 'a', C @=< 'z' -> true ; C @>= 'A', C @=< 'Z' ).
latin_upper(C) :- C @>= 'A', C @=< 'Z'.

letter(C) :- ( uk_letter(C) -> true ; latin(C) ).
word_char(C) :- ( letter(C) -> true ; digit(C) ).

space_char(' ').
space_char('\t').
space_char('\n').
space_char('\r').

lower(Cs, Ls) :- maplist(lower_char, Cs, Ls).

%  Table lookups (indexed on the character): faster than code arithmetic.
lower_char(C, L) :- ( lc_map(C, L0) -> L = L0 ; L = C ).

lc_map('А','а'). lc_map('Б','б'). lc_map('В','в'). lc_map('Г','г'). lc_map('Д','д').
lc_map('Е','е'). lc_map('Ж','ж'). lc_map('З','з'). lc_map('И','и'). lc_map('Й','й').
lc_map('К','к'). lc_map('Л','л'). lc_map('М','м'). lc_map('Н','н'). lc_map('О','о').
lc_map('П','п'). lc_map('Р','р'). lc_map('С','с'). lc_map('Т','т'). lc_map('У','у').
lc_map('Ф','ф'). lc_map('Х','х'). lc_map('Ц','ц'). lc_map('Ч','ч'). lc_map('Ш','ш').
lc_map('Щ','щ'). lc_map('Ъ','ъ'). lc_map('Ы','ы'). lc_map('Ь','ь'). lc_map('Э','э').
lc_map('Ю','ю'). lc_map('Я','я'). lc_map('Є','є'). lc_map('І','і'). lc_map('Ї','ї').
lc_map('Ґ','ґ').
lc_map('A',a). lc_map('B',b). lc_map('C',c). lc_map('D',d). lc_map('E',e). lc_map('F',f).
lc_map('G',g). lc_map('H',h). lc_map('I',i). lc_map('J',j). lc_map('K',k). lc_map('L',l).
lc_map('M',m). lc_map('N',n). lc_map('O',o). lc_map('P',p). lc_map('Q',q). lc_map('R',r).
lc_map('S',s). lc_map('T',t). lc_map('U',u). lc_map('V',v). lc_map('W',w). lc_map('X',x).
lc_map('Y',y). lc_map('Z',z).

upper_char(C, U) :-
    char_code(C, X),
    (   X >= 0x430, X =< 0x44F -> Y is X - 32
    ;   X =:= 0x454 -> Y = 0x404
    ;   X =:= 0x456 -> Y = 0x406
    ;   X =:= 0x457 -> Y = 0x407
    ;   X =:= 0x491 -> Y = 0x490
    ;   X >= 0'a, X =< 0'z -> Y is X - 32
    ;   Y = X
    ),
    char_code(U, Y).

capitalize([], []).
capitalize([C|Cs], [U|Cs]) :- upper_char(C, U).

% ---------------------------------------------------------------------------
% DCG helpers (greedy where it matters)
% ---------------------------------------------------------------------------

digit(D) --> [D], { digit(D) }.

digits([D|Ds]) --> digit(D), digits_rest(Ds).
digits_rest([D|Ds]) --> digit(D), !, digits_rest(Ds).
digits_rest([]) --> [].

%  exactly N digits, not followed by another digit
digits_n(N, Ds) --> { length(Ds, N) }, digs(Ds), not_ahead(digit(_)).
digs([]) --> [].
digs([D|Ds]) --> digit(D), digs(Ds).

sp --> [C], { C == ' ' ; C == '\t' }.
spaces --> sp, opt_spaces.
opt_spaces --> sp, !, opt_spaces.
opt_spaces --> [].

lit([]) --> [].
lit([C|Cs]) --> [C], lit(Cs).

lit_ci([]) --> [].
lit_ci([C|Cs]) --> [X], { lower_char(X, L), lower_char(C, L) }, lit_ci(Cs).

letters([C|Cs]) --> [C], { letter(C) }, letters_rest(Cs).
letters_rest([C|Cs]) --> [C], { letter(C) }, !, letters_rest(Cs).
letters_rest([]) --> [].

any_of(Set, C) --> [C], { memberchk(C, Set) }.

rest(R, R, []).

ahead(G, S, S) :- phrase(G, S, _).
not_ahead(G, S, S) :- \+ phrase(G, S, _).
eos([], []).
word_end --> not_ahead(wc).
wc --> [C], { word_char(C) }.

% ---------------------------------------------------------------------------
% Looking behind: passes get the text before the match reversed.
% ---------------------------------------------------------------------------

prev_char([C|_], C).
prev_is_word([C|_]) :- word_char(C).
prev_not_word([]).
prev_not_word([C|_]) :- \+ word_char(C).

% ---------------------------------------------------------------------------
% List utilities
% ---------------------------------------------------------------------------

chars_number(Cs, N) :- catch(number_chars(N, Cs), _, fail), integer(N).

split_on(Sep, Cs, Parts) :-
    (   append(A, [Sep|B], Cs) -> Parts = [A|Ps], split_on(Sep, B, Ps)
    ;   Parts = [Cs]
    ).

join_with(_, [], []).
join_with(_, [W], W) :- !.
join_with(Sep, [W|Ws], Cs) :- join_with(Sep, Ws, R), append(Sep, R, R1), append(W, R1, Cs).

trim(Cs, T) :- drop_sp(Cs, A), reverse(A, RA), drop_sp(RA, RB), reverse(RB, T).
drop_sp([C|Cs], R) :- space_char(C), !, drop_sp(Cs, R).
drop_sp(Cs, Cs).

strip_prefix(P, Cs, R) :- append(P, R, Cs).
starts_with(Cs, P) :- append(P, _, Cs), !.
ends_with(Cs, S) :- append(_, S, Cs), !.
contains(_, []) :- !.
contains(Cs, [S|Ss]) :- contains_(Cs, S, Ss).
contains_([C|Cs], S, Ss) :- ( C == S, is_prefix(Ss, Cs) -> true ; contains_(Cs, S, Ss) ).
is_prefix([], _).
is_prefix([X|Xs], [Y|Ys]) :- X == Y, is_prefix(Xs, Ys).

replace_all(_, _, [], []) :- !.
replace_all(From, To, Cs, Out) :-
    (   From = [F|_], Cs = [F|_], append(From, Rest, Cs)
    ->  replace_all(From, To, Rest, Out1), append(To, Out1, Out)
    ;   Cs = [C|T], Out = [C|Out1], replace_all(From, To, T, Out1)
    ).

%  Collapses runs of spaces/tabs to one space.
collapse_spaces([], []).
collapse_spaces([C|Cs], Out) :-
    (   ( C == ' ' ; C == '\t' )
    ->  drop_blank(Cs, Rest), Out = [' '|Out1], collapse_spaces(Rest, Out1)
    ;   Out = [C|Out1], collapse_spaces(Cs, Out1)
    ).
drop_blank([C|Cs], R) :- ( C == ' ' ; C == '\t' ), !, drop_blank(Cs, R).
drop_blank(Cs, Cs).

has_digit(Cs) :- member(C, Cs), digit(C), !.
has_latin(Cs) :- member(C, Cs), latin(C), !.
