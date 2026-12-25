import re


def normalize_phone(phone: str) -> str | None:
    number = re.sub(r"[\s().-]", "", phone)
    if re.fullmatch(r"0[35789][0-9]{8}", number):
        return "+84" + number[1:]
    return number if re.fullmatch(r"\+[1-9][0-9]{7,14}", number) else None
