package app.opportunitydesk;

import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.temporal.TemporalAdjusters;
import java.util.Locale;
import java.util.regex.Pattern;

record AssistantCommand(Kind kind, int minutes, int mood, int energy) {
    enum Kind { MORNING, TODAY, FOCUS, CONFLICTS, NEXT, DEADLINES, WEEK, REVIEW, RADAR, CHECK_IN, REMOTE, COMPARE, RESCUE, TARGETS, PREFERENCES, HELP }
    private static final Pattern MINUTES = Pattern.compile("\\b(\\d{1,3}|five|ten|fifteen|twenty[- ]five|twenty|thirty|forty[- ]five|forty|sixty)\\s*min(?:ute)?s?\\b");
    private static final Pattern MOOD = Pattern.compile("\\bmood(?:\\s+is)?\\s+([1-5]|one|two|three|four|five)\\b");
    private static final Pattern ENERGY = Pattern.compile("\\benergy(?:\\s+is)?\\s+([1-5]|one|two|three|four|five)\\b");
    private static final Pattern NOTE = Pattern.compile("(?is)^(?:remember(?: this)?|save (?:a )?note|take a note|note this|नोट कर लो|note kar lo)(?:\\s*[:;,]\\s*|\\s+)(.*)$");
    private static final Pattern NOTE_SEARCH = Pattern.compile("(?is)^(?:find (?:my )?notes (?:about|for)|(?:search|look up) (?:my )?notes(?: (?:for|about))?|नोट ढूँढो|नोट ढूंढो|note (?:dhundo|dhoondo))(?:(?:\\s*[:;,]\\s*|\\s+)(.*?))?[.!?।]*$");
    private static final Pattern GOAL = Pattern.compile("(?is)^(?:set|add|create) (?:a |my )?goal(?:\\s*:\\s*|\\s+to\\s+)(.+)$");
    private static final Pattern GREETING = Pattern.compile("(?i)^(?:hey[, ]+bro|(?:(?:hey|हे)[, ]+)?(?:orion|oriyan|ओरियन|ओरायन|ओरिऑन))(?:[,.:!? ]+|$)");
    private static final Pattern CAPTURE = Pattern.compile("(?i)^(?:i (?:just )?found|capture) (?:a |an |this )?(hackathon|internship|scholarship|opportunity)(?=$|[ :,.!?])[ :,.!?]*(.*)$");
    private static final Pattern DEADLINE_CHANGE = Pattern.compile("^(?:(?:my |the )?(?:(hackathon|internship|scholarship|opportunity) )?)deadline (?:moved to|is now) (.+)$");
    private static final Pattern PROTECTED_DAY = Pattern.compile("^(?:un)?protect (today|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday)$");
    private static final Pattern SET_TARGET = Pattern.compile("^set (?:a |my )?(daily|weekly) (?:focus )?target (?:of |to )?(.+)$");
    private static final Pattern RESUME = Pattern.compile("(?is)^continue (?:my )?(.+?)\\s*[.!?]*$");
    private static final Pattern RESUME_NOTE = Pattern.compile("(?is)^(?:save|remember) (?:the )?next step for (.+?):\\s*(.+)$");

    record Capture(String type, String detail) {}
    record DeadlineChange(String type, LocalDate date) {}
    record TargetDraft(boolean weekly, int minutes) {}
    record ResumeNote(String project, String detail) {}

    static String resumeProject(String input) {
        var match = RESUME.matcher(withoutGreeting(input));
        return match.matches() ? match.group(1).trim() : "";
    }

    static ResumeNote resumeNote(String input) {
        var match = RESUME_NOTE.matcher(withoutGreeting(input));
        return match.matches() ? new ResumeNote(match.group(1).trim(), match.group(2).trim()) : null;
    }

    static Capture capture(String input) {
        var match = CAPTURE.matcher(withoutGreeting(input));
        if (!match.matches()) return null;
        String type = match.group(1).toLowerCase(Locale.ROOT);
        String detail = match.group(2).trim();
        if (detail.toLowerCase(Locale.ROOT).matches("i (?:might enter|could enter|want to apply for)[.!?]*")) detail = "";
        return new Capture(type.equals("opportunity") ? "Other" : Character.toUpperCase(type.charAt(0)) + type.substring(1), detail);
    }

    static String normalized(String input) {
        return withoutGreeting(input).toLowerCase(Locale.ROOT).replace('’', '\'').trim().replaceFirst("[.!?]+$", "");
    }

    static LocalDate protectedDay(String text, LocalDate now) {
        var match = PROTECTED_DAY.matcher(text);
        if (!match.matches()) return null;
        String day = match.group(1);
        if (day.equals("today")) return now;
        if (day.equals("tomorrow")) return now.plusDays(1);
        return now.with(TemporalAdjusters.nextOrSame(DayOfWeek.valueOf(day.toUpperCase(Locale.ROOT))));
    }

    static TargetDraft targetDraft(String input) {
        var match = SET_TARGET.matcher(normalized(input));
        if (!match.matches()) return null;
        int minutes = number(MINUTES, match.group(2));
        return minutes == 0 ? null : new TargetDraft(match.group(1).equals("weekly"), minutes);
    }

    static DeadlineChange deadlineChange(String input, LocalDate today) {
        var match = DEADLINE_CHANGE.matcher(normalized(input));
        if (!match.matches()) return null;
        String date = match.group(2);
        LocalDate day = protectedDay("protect " + date, today);
        if (day == null) {
            try {
                day = LocalDate.parse(date);
            } catch (java.time.DateTimeException error) {
                return null;
            }
        }
        return day.isBefore(today) ? null : new DeadlineChange(match.group(1), day);
    }

    static String withoutGreeting(String input) {
        return GREETING.matcher(input.trim()).replaceFirst("");
    }

    static String noteText(String words) {
        var match = NOTE.matcher(withoutGreeting(words));
        return match.matches() ? match.group(1).trim() : "";
    }

    // Null means this was a different command. An empty query opens all notes.
    static String noteQuery(String words) {
        if (normalized(words).replaceFirst("।$", "").matches(
            "(?:show|open|read|search) (?:my |saved |voice )?notes|मेरे नोट दिखाओ|mere notes dikhao")) return "";
        var match = NOTE_SEARCH.matcher(withoutGreeting(words));
        if (!match.matches()) return null;
        return match.group(1) == null ? "" : match.group(1).trim();
    }

    static boolean hindiNote(String words) {
        return withoutGreeting(words).toLowerCase(Locale.ROOT)
            .matches("(?s)^(?:नोट |मेरे नोट |note (?:kar lo|dhundo|dhoondo)|mere notes dikhao).*");
    }

    static boolean noteMatches(String text, String query) {
        String value = java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFC).toLowerCase(Locale.ROOT);
        String filter = java.text.Normalizer.normalize(query.trim(), java.text.Normalizer.Form.NFC).toLowerCase(Locale.ROOT);
        for (String term : filter.split("(?U)\\s+")) {
            if (!value.contains(term)) return false;
        }
        return true;
    }

    static String goalText(String words) {
        var match = GOAL.matcher(withoutGreeting(words));
        return match.matches() ? match.group(1).trim() : "";
    }

    static boolean savePrevious(String words) {
        return words.trim().toLowerCase(Locale.ROOT).replaceFirst("[.!?]+$", "")
            .matches("save (?:that|this)(?: as a note)?|remember (?:that|this)");
    }

    static boolean research(String words) {
        String text = words.trim().toLowerCase(Locale.ROOT);
        if (noteQuery(words) != null || text.matches("(?s).*(?:look up|search) my (?:calendar|schedule|plans?|work list|tasks|goals)\\b.*")) return false;
        return text
            .matches("(?s)^(?:(?:can|could|would) you\\s+|please\\s+)?(?:research|look up|find online|search(?: the web)?(?: for)?|browse(?: the web)?(?: for)?|verify|check eligibility for|follow up(?: on)?)\\b.*");
    }

    static AssistantCommand parse(String input) {
        String text = withoutGreeting(input).toLowerCase(Locale.ROOT).replace('’', '\'');
        int minutes = number(MINUTES, text);
        if (minutes == 0 && (text.contains("one hour") || text.contains("an hour") || text.contains("1 hour"))) minutes = 60;
        int mood = number(MOOD, text);
        int energy = number(ENERGY, text);
        Kind kind;
        String command = normalized(input);
        if (command.matches("start my day|morning (?:brief|briefing|routine)")) kind = Kind.MORNING;
        else if (command.matches("start (?:my )?(?:focus|hackathon)(?: mode| session)?")) kind = Kind.FOCUS;
        else if (command.matches("(?:check|show|fix)(?: my)? (?:calendar |focus )?conflicts")) kind = Kind.CONFLICTS;
        else if (text.contains("deadline rescue") || text.contains("missed") && (text.contains("prep") || text.contains("session"))
            || text.contains("rescue my plan") || text.contains("replan my week")) kind = Kind.RESCUE;
        else if (normalized(input).matches("(?:show |how am i doing on )?my (?:daily |weekly |focus )?targets?|(?:show )?(?:my )?target progress")) kind = Kind.TARGETS;
        else if ((text.contains("compare") || text.contains("which") || text.contains("pick"))
            && (text.contains("opportunit") || text.contains("hackathon") || text.contains("internship") || text.contains("scholarship"))) kind = Kind.COMPARE;
        else if (text.contains("my preferences") || text.contains("assistant preferences")) kind = Kind.PREFERENCES;
        else if (text.contains("remote laptop") || text.contains("remote desktop") ||
            (text.contains("laptop") && (text.contains("connect") || text.contains("control")))) kind = Kind.REMOTE;
        else if (text.contains("check-in") || text.contains("check in") || text.contains("log mood") || mood > 0) kind = Kind.CHECK_IN;
        else if (text.contains("review") || text.contains("how am i doing") || text.contains("progress")) kind = Kind.REVIEW;
        else if (text.contains("deadline") || text.contains("due") || text.contains("registration")) kind = Kind.DEADLINES;
        else if (text.trim().replaceFirst("[.!?]+$", "").matches(
            "plan (?:my day|today)|daily (?:plan|brief|briefing)|(?:give me |show me )?my (?:daily (?:plan|brief|briefing)|plan for today)|what should i do today|what(?:'s| is) on my schedule today")) kind = Kind.TODAY;
        else if (text.contains("week") || text.contains("schedule")) kind = Kind.WEEK;
        else if (text.contains("radar") || text.contains("new opportunities") || text.contains("source")) kind = Kind.RADAR;
        else if (minutes > 0 || text.contains("prep") || text.contains("next") || text.contains("today") ||
            text.contains("what should") || text.contains("what can") || text.contains("right now")) kind = Kind.NEXT;
        else kind = Kind.HELP;
        if (energy == 0) {
            if (text.contains("low energy") || text.contains("tired") || text.contains("exhausted")) energy = 2;
            else if (text.contains("high energy")) energy = 5;
        }
        return new AssistantCommand(kind, minutes == 0 ? 0 : Math.max(5, Math.min(120, minutes)), mood, energy);
    }

    private static int number(Pattern pattern, String text) {
        var match = pattern.matcher(text);
        if (!match.find()) return 0;
        String number = match.group(1).replace('-', ' ');
        return switch (number) {
            case "one" -> 1;
            case "two" -> 2;
            case "three" -> 3;
            case "four" -> 4;
            case "five" -> 5;
            case "ten" -> 10;
            case "fifteen" -> 15;
            case "twenty" -> 20;
            case "twenty five" -> 25;
            case "thirty" -> 30;
            case "forty" -> 40;
            case "forty five" -> 45;
            case "sixty" -> 60;
            default -> Integer.parseInt(number);
        };
    }
}
