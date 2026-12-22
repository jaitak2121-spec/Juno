import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'desktop/mac'))
from speak import segments

parts = list(segments("Your meeting starts at six. उससे पहले पढ़ लेते हैं। Kal ka plan bhi ready hai. What should I do now?"))
assert [speaker for speaker, _ in parts] == ["af_heart", "hf_beta", "hf_beta", "af_heart"]
assert parts[2][1] == "कल का प्लान भी रेडी है."
assert list(segments("Play my favourite band"))[0][0] == "af_heart"
assert list(segments("Hello! Aaj ka plan batao."))[-1][0] == "hf_beta"
print("Mac voice routing passed")
