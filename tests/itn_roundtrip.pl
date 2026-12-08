:- encoding(utf8).
% Round trip: denormalize(normalize(X)) == X for every written form the ITN
% grammar produces. Usage: swipl tests/itn_roundtrip.pl
:- use_module('../tn').
:- initialization(main, main).

main :-
    set_stream(user_output, encoding(utf8)),
    findall(X, case(X), Xs),
    foldl(check, Xs, 0-[], Ok-Bad), length(Xs, N),
    format("ITN round trip: ~d/~d~n", [Ok, N]),
    reverse(Bad, Bs), forall((nth1(I, Bs, B), I =< 25), (B = f(X, T, Y), format("  ~s -> ~s -> ~s~n", [X, T, Y]))),
    ( Bad == [] -> halt(0) ; halt(1) ).

check(X, Ok0-Bad0, Ok-Bad) :-
    normalize(X, T), denormalize(T, Y),
    ( Y == X -> Ok is Ok0 + 1, Bad = Bad0 ; Ok = Ok0, Bad = [f(X, T, Y)|Bad0] ).

sample(L, H, N) :- between(1, 40, I), N is L + (I * 7919 + I * I * 31) mod (H - L + 1).

case(X) :- sample(10, 999999, N), format(string(X), "~d", [N]).
case(X) :- member(N, [10, 11, 21, 99, 100, 101, 1000, 1002, 2002, 21000, 1000000, 1234567]), format(string(X), "~d", [N]).
case(X) :- sample(1, 999, N), member(U, ["кг", "км", "хв", "год", "т"]), format(string(X), "~d ~s", [N, U]).
case(X) :- sample(1, 300, N), member(Nn, ["користувач", "файл", "документ"]), noun_form(Nn, N, F), format(string(X), "~d ~s", [N, F]).
case(X) :- sample(1, 28, D), M is 1 + D mod 12, Y is 1990 + D, format(string(X), "~|~`0t~d~2+.~|~`0t~d~2+.~d", [D, M, Y]).
case(X) :- sample(0, 23, H), Mi is (H * 7) mod 60, Mi > 0, ( H =:= 0 -> format(string(X), "00:~|~`0t~d~2+", [Mi]) ; format(string(X), "~d:~|~`0t~d~2+", [H, Mi]) ).
case(X) :- sample(1, 23, H), Mi is (H * 11) mod 60, format(string(X), "о ~d:~|~`0t~d~2+", [H, Mi]).
case(X) :- sample(1900, 2099, Y), member(W, ["рік", "року", "році"]), format(string(X), "~d ~s", [Y, W]).
case(X) :- member(R-W, ["XIX"-"століття", "XX"-"століття", "XXI"-"століття"]), format(string(X), "~s ~s", [R, W]).
case(X) :- sample(1, 11, N), member(W, ["клас", "місце", "поверх"]), suffix_for(W, S), format(string(X), "~d-~s ~s", [N, S, W]).
case(X) :- sample(1, 100, N), format(string(X), "~d%", [N]).
case(X) :- member(X, ["12,5%", "2,5 кг", "0,05", "3,14", "1234,56 грн", "5 грн", "21 грн"]).

noun_form("користувач", N, F) :- plural(N, "користувач", "користувачі", "користувачів", F).
noun_form("файл", N, F) :- plural(N, "файл", "файли", "файлів", F).
noun_form("документ", N, F) :- plural(N, "документ", "документи", "документів", F).
plural(N, O, Fw, M, F) :- M10 is N mod 10, M100 is N mod 100,
    ( M10 =:= 1, M100 =\= 11 -> F = O ; M10 >= 2, M10 =< 4, \+ (M100 >= 12, M100 =< 14) -> F = Fw ; F = M ).
suffix_for("клас", "й"). suffix_for("місце", "е"). suffix_for("поверх", "й").
