package app.opportunitydesk;

import java.io.*;
import java.util.*;
import java.util.regex.Pattern;

/** Choose one speaker per clause. Keep common English loanwords inside Hindi. */
final class ReplyLanguage {
    record Part(String text, boolean hindi) {}
    private final Map<String,String> words = new HashMap<>();
    private static final Pattern DEV = Pattern.compile("[\u0900-\u0963]");
    private static final Pattern WORD = Pattern.compile("[A-Za-z]+");
    private static final Set<String> WEAK = new HashSet<>(Arrays.asList(
        "ab mat han sun kar ho hai hu tha thi mere hum ham ka ki ke ko se par pe sham din ek bas band sab ye woh".split(" ")));

    ReplyLanguage(InputStream stream) throws IOException {
        try (var reader = new BufferedReader(new InputStreamReader(stream, java.nio.charset.StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null;) {
                String[] pair = line.split(" ");
                if (pair.length == 2) words.put(pair[0], pair[1]);
            }
        }
    }

    List<Part> split(String text) {
        var parts = new ArrayList<Part>();
        for (String clause : text.trim().split("(?<=[.!?।;,])\\s+|\\n+")) {
            var match = WORD.matcher(clause);
            int hits = 0;
            boolean hindi = DEV.matcher(clause).find();
            var converted = new StringBuffer();
            while (match.find()) {
                String word = match.group().toLowerCase(Locale.ROOT);
                if (words.containsKey(word)) {
                    if (++hits >= 2 || !WEAK.contains(word)) hindi = true;
                    match.appendReplacement(converted, words.get(word));
                }
            }
            match.appendTail(converted);
            String rendered = hindi ? converted.toString().replaceAll("(कर|बता|खोल|बना|रख) do\\b", "$1 दो") : clause;
            if (hindi) {
                String[] en = "plan meeting focus time schedule task tasks work study start call ready deadline break today project notes".split(" ");
                String[] hi = "प्लान मीटिंग फोकस टाइम शेड्यूल टास्क टास्क्स वर्क स्टडी स्टार्ट कॉल रेडी डेडलाइन ब्रेक टुडे प्रोजेक्ट नोट्स".split(" ");
                for (int i = 0; i < en.length; i++) rendered = rendered.replaceAll("(?i)\\b" + en[i] + "\\b", hi[i]);
            }
            if (!rendered.trim().isEmpty()) parts.add(new Part(rendered.trim(), hindi));
        }
        return parts;
    }
}
