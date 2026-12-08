%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(abbreviations, [ normalize_abbreviations/2, expand_abbreviations/2,
                           transliterate_to_cyrillic/2, letter_name/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module(structural).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/abbreviations.rs: lexicon abbreviations ("і т. д."),
    spelling unknown Cyrillic acronyms letter by letter, Latin transliteration. */

ab_word_char(C) :- ( is_uk(C) -> true ; latin(C) -> true ; digit(C) ).

normalize_abbreviations(T, Out) :- ab_scan(T, [], T, Out).

%  ab_scan(Rest, BeforeReversed, Whole, Out)
ab_scan([], _, _, []).
ab_scan(Cs, Before, Whole, Out) :-
    Cs = [First|_],
    (   abbreviation(Key, Exp),
        ab_match_key(Key, Cs, Rest),
        Key = [KS|_], last(Key, KE),
        ( ab_word_char(KS) -> \+ ( Before = [P|_], ab_word_char(P) ) ; true ),
        ( ab_word_char(KE) -> \+ ( Rest = [N|_], ab_word_char(N) ) ; true ),
        ab_consumed(Cs, Rest, Surface),
        exclude(space_char, Surface, S1), lower(S1, Compact),
        exclude(space_char, Key, K1), lower(K1, Compact)
    ->  ( upper_uk(First) -> capitalize_first_letter(Exp, E1) ; E1 = Exp ),
        ( last(Key, ('.')), Rest == [] -> append(E1, ".", E2) ; E2 = E1 ),
        append(E2, Out1, Out),
        ab_rev_append(Surface, Before, Before1),
        ab_scan(Rest, Before1, Whole, Out1)
    ;   Cs = [C|Cs1], Out = [C|Out1], ab_scan(Cs1, [C|Before], Whole, Out1)
    ).

%  Key characters: ' ' skips spaces; '.' skips spaces, needs '.', then skips spaces.
ab_match_key([], Cs, Cs).
ab_match_key([K|Ks], Cs, Rest) :-
    (   K == ' ' -> ab_skip(Cs, Cs1), ab_match_key(Ks, Cs1, Rest)
    ;   K == ('.') -> ab_skip(Cs, [('.')|Cs1]), ( Ks == [] -> Cs2 = Cs1 ; ab_skip(Cs1, Cs2) ), ab_match_key(Ks, Cs2, Rest)
    ;   Cs = [C|Cs1], lower_char(K, L), lower_char(C, L), ab_match_key(Ks, Cs1, Rest)
    ).
ab_skip([' '|Cs], R) :- !, ab_skip(Cs, R).
ab_skip(Cs, Cs).

ab_consumed(Cs, Rest, []) :- Cs == Rest, !.
ab_consumed([C|Cs], Rest, [C|S]) :- ab_consumed(Cs, Rest, S).

ab_rev_append([], B, B).
ab_rev_append([C|Cs], B0, B) :- ab_rev_append(Cs, [C|B0], B).

% ---------------------------------------------------------------------------
% Unknown Cyrillic acronyms: ПТУ -> пе те у (only runs without a vowel)
% ---------------------------------------------------------------------------

expand_abbreviations([], []).
expand_abbreviations([C|Cs], Out) :-
    (   upper_uk(C)
    ->  ab_upper_run([C|Cs], Run, Rest),
        (   ( Run = [_] ; member(V, Run), memberchk(V, "АЕЄИІЇОУЮЯ") )
        ->  append(Run, Out1, Out)
        ;   maplist(letter_name, Run, Names), unwords(Names, Spelled), append(Spelled, Out1, Out)
        ),
        expand_abbreviations(Rest, Out1)
    ;   Out = [C|Out1], expand_abbreviations(Cs, Out1)
    ).
ab_upper_run([C|Cs], [C|R], Rest) :- upper_uk(C), !, ab_upper_run(Cs, R, Rest).
ab_upper_run(Cs, [], Cs).

letter_name('А', "а").  letter_name('Б', "бе").  letter_name('В', "ве").  letter_name('Г', "ге").
letter_name('Ґ', "ґе"). letter_name('Д', "де").  letter_name('Е', "е").   letter_name('Є', "є").
letter_name('Ж', "же"). letter_name('З', "зе").  letter_name('И', "и").   letter_name('І', "і").
letter_name('Ї', "ї").  letter_name('Й', "йот"). letter_name('К', "ка").  letter_name('Л', "ел").
letter_name('М', "ем"). letter_name('Н', "ен").  letter_name('О', "о").   letter_name('П', "пе").
letter_name('Р', "ер"). letter_name('С', "ес").  letter_name('Т', "те").  letter_name('У', "у").
letter_name('Ф', "еф"). letter_name('Х', "ха").  letter_name('Ц', "це").  letter_name('Ч', "че").
letter_name('Ш', "ша"). letter_name('Щ', "ща").  letter_name('Ь', "м'який знак").
letter_name('Ю', "ю").  letter_name('Я', "я").

% ---------------------------------------------------------------------------
% Latin -> Cyrillic transliteration (three-, two-, then one-letter keys)
% ---------------------------------------------------------------------------

transliterate_to_cyrillic([], []).
transliterate_to_cyrillic(Cs, Out) :-
    Cs = [C|Cs1],
    (   latin(C)
    ->  (   member(N, [3, 2, 1]), length(K, N), append(K, Rest, Cs),
            maplist(latin, K), lower(K, KL), translit(KL, V)
        ->  append(V, Out1, Out), transliterate_to_cyrillic(Rest, Out1)
        ;   Out = [C|Out1], transliterate_to_cyrillic(Cs1, Out1)
        )
    ;   diacritic(C, V) -> append(V, Out1, Out), transliterate_to_cyrillic(Cs1, Out1)
    ;   Out = [C|Out1], transliterate_to_cyrillic(Cs1, Out1)
    ).

translit("a", "а"). translit("b", "б"). translit("c", "к"). translit("d", "д").
translit("e", "е"). translit("f", "ф"). translit("g", "г"). translit("h", "г").
translit("i", "і"). translit("j", "дж"). translit("k", "к"). translit("l", "л").
translit("m", "м"). translit("n", "н"). translit("o", "о"). translit("p", "п").
translit("q", "к"). translit("r", "р"). translit("s", "с"). translit("t", "т").
translit("u", "у"). translit("v", "в"). translit("w", "в"). translit("x", "кс").
translit("y", "и"). translit("z", "з"). translit("sh", "ш"). translit("ch", "ч").
translit("zh", "ж"). translit("kh", "х"). translit("ts", "ц"). translit("yu", "ю").
translit("ya", "я"). translit("ye", "є"). translit("yi", "ї"). translit("oo", "у").
translit("ee", "і"). translit("sch", "щ").

diacritic(C, V) :-
    member(Set-V, [ "áàâãåāăąÁÀÂÃÅĀĂĄ"-"а", "äÄéèêëēėęÉÈÊËĒĖĘ"-"е", "íìîïīÍÌÎÏĪ"-"і",
                    "óòôõöōÓÒÔÕÖŌ"-"о", "úùûūÚÙÛŪ"-"у", "üÜ"-"ю", "çÇ"-"с", "ñÑ"-"нь",
                    "ß"-"сс", "łŁ"-"л", "ýÿÝŸ"-"и" ]),
    memberchk(C, Set), !.
