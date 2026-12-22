package app.opportunitydesk;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class Handoff {
    static final int MAX_BYTES = 4 * 1024 * 1024;

    static JSONObject snapshot(List<JSONObject> opportunities, List<JSONObject> goals, List<JSONObject> sessions,
                               List<JSONObject> checkIns, List<JSONObject> targets, List<JSONObject> focus, boolean includeMood) {
        var file = new JSONObject();
        DeskData.put(file, "format", "opportunity-desk");
        DeskData.put(file, "version", 1);
        DeskData.put(file, "opportunities", new JSONArray(opportunities));
        DeskData.put(file, "goals", new JSONArray(goals));
        DeskData.put(file, "sessions", new JSONArray(sessions));
        DeskData.put(file, "targets", new JSONArray(targets));
        DeskData.put(file, "focus", new JSONArray(focus));
        var checklists = new JSONObject();
        for (String type : new String[]{"Hackathon", "Internship", "Scholarship", "Other"}) {
            var labels = new JSONArray();
            for (var step : Planner.steps(type)) labels.put(step.label());
            DeskData.put(checklists, type, labels);
        }
        DeskData.put(file, "checklists", checklists);
        if (includeMood) DeskData.put(file, "checkIns", new JSONArray(checkIns));
        return file;
    }

    static JSONObject read(InputStream input) throws IOException, JSONException {
        if (input == null) throw new IOException("File could not be opened.");
        var output = new ByteArrayOutputStream();
        byte[] chunk = new byte[8192];
        int bytes;
        while ((bytes = input.read(chunk)) != -1) {
            if (output.size() + bytes > MAX_BYTES) throw new IOException("File exceeds 4 MB.");
            output.write(chunk, 0, bytes);
        }
        JSONObject file = new JSONObject(new String(output.toByteArray(), StandardCharsets.UTF_8));
        if (!"opportunity-desk".equals(file.optString("format")) || file.optInt("version") != 1) {
            throw new IOException("Choose a version 1 Orion handoff file.");
        }
        if (file.has("workLists")) {
            var lists = file.optJSONObject("workLists");
            if (lists == null) throw new IOException("Malformed work lists.");
            for (String device : new String[]{"android", "mac"}) {
                if (lists.has(device) && (!(lists.opt(device) instanceof String) || lists.optString(device).length() > 20_000)) {
                    throw new IOException("Invalid shared work list.");
                }
            }
        }
        for (String key : new String[]{"opportunities", "goals", "sessions", "checkIns", "targets", "focus"}) {
            JSONArray rows = file.optJSONArray(key);
            if (rows == null && file.has(key)) throw new IOException("Malformed " + key + " data.");
            if (rows == null) continue;
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.optJSONObject(i);
                if (row == null) throw new IOException("Malformed " + key + " row.");
                validate(key, row);
            }
        }
        return file;
    }

    private static void validate(String collection, JSONObject row) throws IOException {
        if (collection.equals("checkIns")) {
            try {
                LocalDate.parse(row.optString("date"));
            } catch (java.time.DateTimeException error) {
                throw new IOException("A check-in has an invalid date.");
            }
            for (String field : new String[]{"mood", "energy"}) {
                if (row.optInt(field) < 1 || row.optInt(field) > 5) throw new IOException("Invalid check-in rating.");
            }
            return;
        }
        if (!row.optString("id").matches("[a-zA-Z0-9-]{1,80}") || row.optString("title").trim().isEmpty()) {
            throw new IOException("An item has an invalid ID or title.");
        }
        if (collection.equals("targets")) {
            try {
                var period = Progress.period(LocalDate.parse(row.optString("date")),
                    java.time.ZoneId.of(row.optString("zone")), row.optBoolean("weekly"));
                period.from();
                period.until();
                int minutes = row.optInt("minutes");
                if (!period.id().equals(row.optString("id")) || minutes < 1 || minutes > (period.weekly() ? 10080 : 1440)) {
                    throw new IOException("Invalid focus target.");
                }
            } catch (java.time.DateTimeException | ArithmeticException error) {
                throw new IOException("Invalid focus target date or time zone.");
            }
        }
        if (collection.equals("focus") && (row.optLong("start") <= 0 || row.optLong("end") <= row.optLong("start")
            || row.optLong("end") - row.optLong("start") > 720 * 60_000L || row.optString("step").trim().isEmpty())) {
            throw new IOException("Invalid focus block.");
        }
        if (collection.equals("opportunities")) {
            String link = row.optString("link");
            var uri = android.net.Uri.parse(link);
            if (!link.isEmpty() && (!"https".equalsIgnoreCase(uri.getScheme()) && !"http".equalsIgnoreCase(uri.getScheme())
                || uri.getHost() == null)) throw new IOException("An opportunity has an invalid link.");
            for (var kind : Deadlines.Kind.values()) {
                if (!row.optString(kind.key).isEmpty() && Deadlines.get(row, kind) == null) {
                    throw new IOException("An opportunity has an invalid date, time, or time zone.");
                }
            }
        }
    }

    static List<JSONObject> merge(List<JSONObject> local, JSONArray incoming, String identity) {
        var merged = new LinkedHashMap<String, JSONObject>();
        for (JSONObject item : local) merged.put(item.optString(identity), item);
        for (int i = 0; incoming != null && i < incoming.length(); i++) {
            JSONObject item = incoming.optJSONObject(i);
            String key = item.optString(identity);
            JSONObject existing = merged.get(key);
            if (existing == null || item.optLong("updatedAt") > existing.optLong("updatedAt")) merged.put(key, item);
        }
        return new ArrayList<>(merged.values());
    }
}
