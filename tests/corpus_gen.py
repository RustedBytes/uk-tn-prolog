"""Generates a randomized differential-test corpus that mixes every feature
the crate covers. Usage: python3 tests/corpus_gen.py N SEED > corpus.txt"""
import random, sys, os

here = os.path.dirname(os.path.abspath(__file__))
data = os.path.join(here, "..", "data")

def tsv(name, col=0):
    out = []
    for line in open(os.path.join(data, name), encoding="utf-8"):
        line = line.rstrip("\n")
        if not line or line.startswith("#"):
            continue
        out.append(line.split("\t"))
    return out[1:]

units = [r[0] for r in tsv("units.tsv")]
nouns = [r[0] for r in tsv("counted_nouns.tsv")]
oblique = [r[0] for r in tsv("counted_oblique.tsv")]
currencies = tsv("currencies.tsv")
codes = [r[0] for r in currencies]
symbols = [r[1] for r in currencies if r[1]]
abbrevs = [r[0] for r in tsv("abbreviations.tsv")]
acronyms = [r[0] for r in tsv("acronyms.tsv")]
brands = [r[0] for r in tsv("brands.tsv")]
english = [r[0] for r in tsv("english_words.tsv")]
tickers = [r[0] for r in tsv("finance_units.tsv")]
months = ["січня", "лютого", "березня", "квітня", "травня", "червня", "липня", "серпня",
          "вересня", "жовтня", "листопада", "грудня", "черв.", "лист.", "січ."]
preps = ["до", "від", "з", "із", "після", "близько", "понад", "без", "у", "в", "на", "о", "об",
         "при", "між", "над", "під", "перед", "серед", "протягом"]
words = ["Ціна", "Сума", "Звіт", "У звіті", "Команда", "Вартість", "Запис", "Ми маємо", "Отже",
         "Там", "Результат", "Він", "Вона", "Компанія"]

R = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)

def n(lo=0, hi=1000): return R.randint(lo, hi)
def big(): return R.choice([n(0, 30), n(0, 1000), n(1000, 99999), n(10**5, 10**9), n(10**9, 10**15)])
def dec(): return f"{n(0, 999)}{R.choice([',', '.'])}{n(0, 99999)}"
def num(): return R.choice([str(big()), dec(), str(n(1, 99))])
def date():
    d, m, y = n(1, 31), n(1, 12), n(1900, 2099)
    return R.choice([f"{d:02d}.{m:02d}.{y}", f"{d}.{m}.{y}", f"{y}-{m:02d}-{d:02d}", f"{d}/{m}/{y}",
                     f"{d} {R.choice(months)} {y}", f"{d} {R.choice(months)}", f"{d:02d}.{m:02d}.{y % 100:02d}",
                     f"{y} рік", f"{y} року", f"у {y} році", f"{y} р.", f"{y}-W{n(1, 53):02d}",
                     f"{d}-{n(1, 31)} {R.choice(months)} {y}", f"{y}-{m:02d}"])
def time_():
    h, mi = n(0, 26), n(0, 61)
    return R.choice([f"{h}:{mi:02d}", f"о {h}:{mi:02d}", f"{h}:{mi:02d}:{n(0, 59):02d}", f"о {n(1, 12)}-й",
                     f"{n(1, 12)}:{mi:02d} {R.choice(['AM', 'PM', 'a.m.'])}", f"{h}:{mi:02d} UTC+{n(0, 15)}",
                     f"{h}:{mi:02d}–{n(0, 23)}:{n(0, 59):02d}", f"{n(1, 20)}:{n(1, 20)}"])
def money():
    a = R.choice([str(n(0, 9999)), dec(), f"{n(1, 999)} {n(100, 999)}", f"{n(1, 9)},{n(100, 999)},{n(100, 999)}"])
    c = R.choice(codes + ["грн", "гривень", "доларів", "євро"])
    s = R.choice(symbols)
    return R.choice([f"{a} {c}", f"{s}{a}", f"{a} {s}", f"{s}{n(1, 99)} {R.choice(['тис', 'млн', 'млрд'])}",
                     f"{n(1, 99)} {R.choice(['тис.', 'млн', 'млрд'])} {c}", f"({a} {c})", f"-{s}{a}"])
def unit():
    u = R.choice(units)
    return R.choice([f"{num()} {u}", f"{num()}{u}", f"{n(1, 50)}-{n(51, 99)} {u}", f"від {n(1, 9)} до {n(10, 99)} {u}",
                     f"{R.choice(preps)} {n(1, 99)} {u}", f"{n(1, 9)} {u}/{R.choice(units)}", f"{num()} ± {n(1, 9)} {u}"])
def counted():
    return R.choice([f"{n(1, 999)} {R.choice(nouns)}", f"{R.choice(preps)} {n(1, 999)} {R.choice(nouns)}",
                     f"{R.choice(['у', 'на', 'в'])} {n(1, 99)} {R.choice(oblique)}", f"з {n(1, 99)} {R.choice(oblique)}"])
def ordinal():
    sfx = R.choice(["й", "го", "му", "м", "а", "у", "е", "х", "им", "ій", "ою", "ша", "ий"])
    return R.choice([f"{n(1, 2100)}-{sfx}", f"{R.choice(['XIX', 'XX', 'XXI', 'ІХ', 'ХХ', 'XV'])} ст.",
                     f"{R.choice(['XIX', 'XX', 'XXI'])} століття", f"{n(1, 11)} клас", f"{n(1, 99)} місце",
                     f"{n(1, 4)} кв. {n(2000, 2030)}", f"{R.choice(['I', 'II', 'III', 'IV'])} кв.", f"{n(2, 99)}-річний"])
def ident():
    return R.choice([f"+380 {n(10, 99)} {n(100, 999)}-{n(10, 99)}-{n(10, 99)}", f"0{n(10, 99)} {n(100, 999)} {n(10, 99)} {n(10, 99)}",
                     f"+{n(1, 99)} {n(10, 999)} {n(100, 9999)} {n(100, 9999)}", f"{n(0, 300)}.{n(0, 300)}.{n(0, 255)}.{n(0, 255)}",
                     f"{n(0, 255)}.{n(0, 255)}.{n(0, 255)}.{n(0, 255)}:{n(1, 70000)}", f"ЄДРПОУ {n(10**7, 10**8 - 1)}",
                     f"справа № {n(100, 999)}/{n(1, 9999)}/{n(10, 26)}", f"індекс {n(10000, 99999):05d}",
                     f"картка {n(1000, 9999)} **** **** {n(1000, 9999)}", f"АА {n(1000, 9999)} КВ", f"паспорт КВ {n(100000, 999999)}",
                     f"user{n(1, 99)}@example.com", f"https://site{n(1, 9)}.ua/path?q={n(1, 99)}", f"#тег{n(1, 9)}",
                     f"@Handle{n(1, 99)}", f"ISBN 978-617-{n(100, 999)}-{n(100, 999)}-{n(0, 9)}", f"v{n(1, 9)}.{n(0, 20)}.{n(0, 9)}",
                     f"Python 3.{n(0, 13)}", f"IPv{R.choice([4, 6])}", f"{n(2, 6)}G", f"A{n(100, 999)}", f"ДСТУ {n(1000, 9999)}:{n(1990, 2024)}"])
def misc():
    return R.choice([f"{num()}%", f"{R.choice(preps)} {n(1, 99)}%", f"{n(1, 50)}-{n(51, 99)}%", f"{n(-30, 40)} °C",
                     f"{n(-30, 40)}°C", f"{dec()}°C", f"{n(1, 20)}e-{n(1, 9)}", f"{n(1, 9)}²", f"{n(1, 9)} × 10^{n(1, 9)}",
                     f"{n(1, 9)}/{n(2, 12)}", f"{n(1, 9)} {n(1, 9)}/{n(2, 12)}", f"{n(1, 9)}½", f"{n(1, 9)} + {n(1, 9)} = {n(2, 18)}",
                     f"{n(1, 9)} ≥ {n(1, 9)}", f"{n(1, 99)} мг/мл", f"{n(90, 150)}/{n(60, 100)} мм рт. ст.", f"№{n(1, 999)}",
                     f"{n(1, 9)} рази на день", f"{R.choice(tickers)} {dec()}", f"{dec()} {R.choice(tickers)}",
                     f"{R.choice(tickers)}/{R.choice(codes)}", f"PT{n(1, 9)}H{n(1, 59)}M", f"P{n(1, 9)}D", f"{n(1, 99)} {R.choice(['тис', 'млн'])}",
                     f"{n(10, 89)}°{n(0, 59)}′{n(0, 59)}″ {R.choice(['N', 'E', 'пн. ш.', 'сх. д.'])}", f"{n(0, 89)}.{n(1000, 9999)} N",
                     f"весна {n(1990, 2030)}", f"на початку {R.choice([1990, 2000, 1980])}-х", f"з {n(1990, 2010)} по {n(2011, 2030)}",
                     f"{n(1990, 2010)}–{n(11, 30)} рр.", f"{n(1, 30)}–{n(31, 99)}", f"-{n(1, 99)}", f"{n(0, 99):03d}"])
def text_bits():
    return R.choice([R.choice(abbrevs), R.choice(acronyms), R.choice(brands).capitalize(), R.choice(english),
                     "Мoва сoлoвʼїна", "пʼять", "“лапки”", "«Обрій»", R.choice(["ч. 2 ст. 19", "п. 3 розд. IV", "м. Київ",
                     "вул. Хрещатик, буд. 1, кв. 7", "просп. Свободи", "с. Буча", "т. ч.", "і т. д."]),
                     R.choice(["PDF", "API", "USB", "ПТУ", "ЗСУ", "НБУ", "ТОВ"]), "`code`", "<b>5 кг</b>"])

gens = [date, time_, money, unit, counted, ordinal, ident, misc, text_bits]
N = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
for _ in range(N):
    parts = [R.choice(gens)() for _ in range(R.randint(1, 3))]
    joiner = R.choice([", ", " і ", " — ", "; ", " "])
    s = R.choice(words) + " " + joiner.join(parts) + R.choice(["", ".", "!", "?"])
    print(s.replace("\n", " "))
