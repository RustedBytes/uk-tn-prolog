:- encoding(utf8).
% Run: swipl -g run_tests -t halt tests/unit.pl
% TN expectations are the ukrainian-tn crate's output (refcli); the full
% differential suites are crate_diff.py, options_diff.sh and golden.pl.
:- use_module('../tn').
:- use_module(library(plunit)).

:- begin_tests(tn).

tn(In, Out)           :- once(normalize(In, S)), S == Out.
tts(In, Out)          :- normalize_preset(tts_friendly, In, S), S == Out.
itn(Spoken, Written)  :- denormalize(Spoken, W), W == Written.

test(cardinal)   :- tn("1234567", "один мільйон двісті тридцять чотири тисячі п'ятсот шістдесят сім").
test(thousand)   :- tn("1002", "тисяча два").
test(feminine)   :- tn("2 год", "дві години").
test(measure)    :- tn("5 кг", "п'ять кілограмів").
test(date)       :- tn("01.05.2024", "перше травня дві тисячі двадцять четвертого року").
test(date_tts)   :- tts("01.05.2024", "першого травня дві тисячі двадцять четвертого року").
test(date_2000)  :- tn("01.01.2000", "перше січня двохтисячного року").
test(range)      :- tn("5–7 кг", "п'ять сім кілограмів").
test(range_tts)  :- tts("5–7 кг", "від п'яти до семи кілограмів").
test(reinflect)  :- tn("21 користувачів", "двадцять один користувач").
test(sentence)   :- tn("Ціна 1 км.", "Ціна один кілометр.").
test(time)       :- tn("14:30", "чотирнадцять годин тридцять хвилин").
test(at_time)    :- tn("о 21:15", "о двадцять першій годині п'ятнадцять хвилин").
test(percent)    :- tn("3,5 %", "три цілих і п'ять десятих відсотка").
test(ordinal)    :- tn("2-й поверх", "другий поверх").
test(century)    :- tn("XXI століття", "двадцять перше століття").
test(temp)       :- tn("−5°C", "мінус п'ять градусів Цельсія").
test(acronym)    :- tn("ЗСУ", "Збройні сили України").
test(phone_tts)  :- tts("+380 67 123 45 67", "плюс три вісім нуль шість сім один два три чотири п'ять шість сім").
test(options)    :- normalize_with([colon_style=ratio], "14:30", S), S == "чотирнадцять до тридцяти".
test(vocabulary) :- normalize_with([vocabulary=["Google"-"гугл"]], "Google Drive", S), S == "гугл дріве".
test(asr)        :- normalize_with([input_tolerance=asr, asr_vocabulary=["автентифікація"]], "автентифікацея", S),
                    S == "автентифікація".

test(itn_card)    :- itn("один мільйон двісті тридцять чотири тисячі п'ятсот шістдесят сім", "1234567").
test(itn_measure) :- itn("п'ять кілограмів", "5 кг").
test(itn_date)    :- itn("перше травня дві тисячі двадцять четвертого року", "01.05.2024").
test(itn_range)   :- itn("від п'яти до семи кілограмів", "5–7 кг").
test(itn_at_time) :- itn("о двадцять першій годині п'ятнадцять хвилин", "о 21:15").
test(itn_clock)   :- itn("пів на третю", "2:30").
test(itn_percent) :- itn("три цілих і п'ять десятих відсотка", "3,5%").
test(itn_money)   :- itn("тисяча двісті тридцять чотири гривні п'ятдесят шість копійок", "1234,56 грн").
test(itn_temp)    :- itn("мінус п'ять градусів Цельсія", "−5 °C").
test(itn_guard)   :- itn("один з нас", "один з нас").
test(itn_sentence):- itn("Два-три дні тому я купив п'ять кілограмів яблук за сто двадцять гривень.",
                         "Два-три дні тому я купив 5 кг яблук за 120 грн.").
test(itn_year)    :- itn("У тисяча дев'ятсот дев'яносто першому році", "У 1991 році").
test(itn_case)    :- itn("з шістдесятьма тестами", "з 60 тестами").
test(itn_decimal) :- itn("десять цілих і п'ять десятих секунди", "10,5 с").
test(itn_acronym) :- itn("товариство з обмеженою відповідальністю", "ТОВ").
test(itn_math)    :- itn("вісім плюс дев'ять дорівнює дванадцять", "8 + 9 = 12").
test(itn_ident)   :- itn("справа номер вісімсот сорок дев'ять слеш тисяча сімсот дев'яносто шість слеш шістнадцять",
                         "справа № 849/1796/16").
test(itn_phone)   :- itn("плюс три вісім нуль дев'ять нуль чотири нуль три шість дев'ять один два", "+380904036912").
test(itn_brand)   :- itn("пайтон три крапка вісім", "Python 3.8").
test(itn_compound):- itn("п'ятнадцятирічний", "15-річний").
test(itn_quarter) :- itn("о чверть на п'яту", "о 4:15").
test(itn_words)   :- itn("Їх було двоє, а нас п'ятеро.", "Їх було двоє, а нас п'ятеро.").
test(itn_checked) :-                       % TN reads every ITN result back
    S = "Запис двадцять другого січня тисяча дев'ятсот п'ятдесят третього року — двісті три чоловіки.",
    denormalize_preset(tts_friendly, S, W), normalize_preset(tts_friendly, W, S).

test(flags) :-
    flag_uncertain("12.03.2024", [span(0, 10, _, _, date, warning)]),
    flag_uncertain_with([numeric_date_order=day_month_year], "12.03.2024", []).

:- end_tests(tn).
