"""Smoke test for the Python bindings: python3 python_smoke.py"""
import time
import uk_tn_prolog as tn

t = time.time()
n = tn.Normalizer()
print(f"load {time.time() - t:.2f}s")
assert n.normalize("5 кг") == "п'ять кілограмів"
assert n.normalize("5–7 кг", preset="tts_friendly") == "від п'яти до семи кілограмів"
print(n.normalize("Зустріч о 14:30, ціна $12.", colon_style="clock"))
print(n.normalize("Google Drive", vocabulary={"Google": "гугл"}))
print(n.normalize("автентифікацея", input_tolerance="asr", asr_vocabulary=["автентифікація"]))
assert n.denormalize("п'ять кілограмів") == "5 кг"
print(n.denormalize("У тисяча дев'ятсот дев'яносто першому році ціна була сто двадцять гривень."))
print(n.denormalize("перше травня", preset="default"))
print(n.flag_uncertain("12.03.2024 о 14:30 $5"))
print(n.flag_uncertain("12.03.2024", numeric_date_order="day_month_year"))
print(n.tokenize("Ціна 1 км."))
print(n.split_sentences("Привіт. Як справи? Добре."))
try:
    n.normalize("x", range_style="Bad Value")
except ValueError as e:
    print("ValueError:", e)
assert n.denormalize_asr("я заплатив тисячу двісті гривень") == "я заплатив 1200 грн"
assert n.denormalize_asr("ну е-е десь пятсот метрів", drop_fillers=True) == "ну десь 500 м"
p = tn.Pool(2)
assert p.denormalize_asr_batch(["о дев'ятій тридцять", "мінус п'ять градусів"]) == ["о 9:30", "−5°"]
outs = p.normalize_batch(["5 кг", "Ціна 1 км.", "о 21:15"], preset="tts_friendly")
print(outs)
assert outs[0] == "п'ять кілограмів"
print(p.denormalize_batch(outs))
try:
    s = tn.Normalizer(engine="swi")
    assert s.normalize("5 кг") == "п'ять кілограмів"
    print("swi engine:", s.denormalize("о двадцять першій годині п'ятнадцять хвилин"))
    sp = tn.Pool(2, engine="swi")
    print("swi pool:", sp.normalize_batch(["5 кг", "12.03.2024"]))
except ValueError as e:
    print("no swi engine in this build:", e)
print("ok")
