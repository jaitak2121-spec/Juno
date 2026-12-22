package app.opportunitydesk;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.regex.Pattern;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONException;
import org.json.JSONObject;

record AppUpdate(String version, String downloadUrl) {
    private static final String REPO = "jaitak2121-spec/Orion";
    private static final String ASSET = "Orion-Android.apk";
    private static final Pattern VERSION = Pattern.compile("(?:0|[1-9][0-9]{0,8})(?:\\.(?:0|[1-9][0-9]{0,8})){2}");

    static AppUpdate check(String installed) throws IOException, JSONException {
        var endpoint = new URL("https://api.github.com/repos/" + REPO + "/releases/latest");
        var connection = (HttpsURLConnection) endpoint.openConnection();
        connection.setConnectTimeout(5000);
        connection.setReadTimeout(5000);
        connection.setInstanceFollowRedirects(false);
        connection.setRequestProperty("Accept", "application/vnd.github+json");
        connection.setRequestProperty("User-Agent", "Orion-Android");
        try {
            if (connection.getResponseCode() != 200) throw new IOException("Release lookup unavailable");
            try (var input = connection.getInputStream()) {
                var body = new ByteArrayOutputStream();
                var buffer = new byte[4096];
                int count;
                while ((count = input.read(buffer)) != -1) {
                    if (body.size() + count > 256 * 1024) throw new IOException("Release response too large");
                    body.write(buffer, 0, count);
                }
                return parse(new JSONObject(new String(body.toByteArray(), StandardCharsets.UTF_8)), installed);
            }
        } finally {
            connection.disconnect();
        }
    }

    static AppUpdate parse(JSONObject release, String installed) throws JSONException {
        if (release.getBoolean("draft") || release.getBoolean("prerelease")) return null;
        String tag = release.getString("tag_name");
        if (!tag.startsWith("v") || installed == null || !isNewer(tag.substring(1), installed)) return null;
        String expected = "https://github.com/" + REPO + "/releases/download/" + tag + "/" + ASSET;
        var assets = release.getJSONArray("assets");
        for (int i = 0; i < assets.length(); i++) {
            var asset = assets.getJSONObject(i);
            if (ASSET.equals(asset.optString("name")) && "uploaded".equals(asset.optString("state"))
                && expected.equals(asset.optString("browser_download_url"))) {
                return new AppUpdate(tag.substring(1), expected);
            }
        }
        return null;
    }

    private static boolean isNewer(String candidate, String installed) {
        if (!VERSION.matcher(candidate).matches() || !VERSION.matcher(installed).matches()) return false;
        String[] next = candidate.split("\\.");
        String[] current = installed.split("\\.");
        for (int i = 0; i < 3; i++) {
            int order = Integer.compare(Integer.parseInt(next[i]), Integer.parseInt(current[i]));
            if (order != 0) return order > 0;
        }
        return false;
    }
}
