package app.opportunitydesk;

import android.app.Activity;
import android.speech.tts.TextToSpeech;
import android.widget.Toast;
import java.util.Comparator;
import java.util.Locale;

final class VoiceOutput {
    private final Activity activity;
    private final LocalVoice local;
    private TextToSpeech engine;
    private boolean initialized;
    private boolean ready;
    private String waiting;
    private Runnable completed;
    private String utterance;

    VoiceOutput(Activity activity) {
        this.activity = activity;
        local = new LocalVoice(activity);
    }

    void speak(String text) {
        speak(text, null);
    }

    void speak(String text, Runnable onComplete) {
        stop();
        completed = onComplete;
        local.speak(text, () -> finish(null), () -> say(text));
    }

    private void say(String text) {
        Locale locale = Locale.forLanguageTag(WorkList.hindi(text) ? "hi-IN" :
            DeskData.prefs(activity).getString("speechLanguage", "en-IN").replace("hi-IN", "en-IN"));
        String language = "hi".equals(locale.getLanguage()) ? "hi" : "en";
        var chosen = !ready ? null : engine.getVoices().stream()
            .filter(candidate -> !candidate.isNetworkConnectionRequired() && language.equals(candidate.getLocale().getLanguage())
                && (candidate.getFeatures() == null || !candidate.getFeatures().contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)))
            .max(Comparator.comparingInt(candidate -> candidate.getLocale().equals(locale) ? 1 : 0)).orElse(null);
        if (chosen != null && engine.setVoice(chosen) == TextToSpeech.SUCCESS) {
            // Android limits the length of a single utterance. The full answer stays on screen.
            int end = Math.min(text.length(), TextToSpeech.getMaxSpeechInputLength());
            if (end < text.length() && Character.isHighSurrogate(text.charAt(end - 1))) end--;
            utterance = java.util.UUID.randomUUID().toString();
            if (engine.speak(text.substring(0, end), TextToSpeech.QUEUE_FLUSH, null, utterance) != TextToSpeech.SUCCESS) finish(utterance);
        } else if (initialized) {
            Toast.makeText(activity, "Install an offline " + ("hi".equals(language) ? "Hindi" : "English") + " voice in Android text-to-speech settings.",
                Toast.LENGTH_LONG).show();
            finish(null);
        } else {
            waiting = text;
            if (engine == null) engine = new TextToSpeech(activity, status ->
                new android.os.Handler(activity.getMainLooper()).post(() -> onReady(status)));
        }
    }

    private void onReady(int status) {
        if (activity.isDestroyed() || engine == null) return;
        initialized = true;
        if (status == TextToSpeech.SUCCESS && engine.getVoices() != null) {
            engine.setOnUtteranceProgressListener(new android.speech.tts.UtteranceProgressListener() {
                @Override public void onStart(String id) {}
                @Override public void onDone(String id) { activity.runOnUiThread(() -> finish(id)); }
                @Override public void onError(String id) { activity.runOnUiThread(() -> finish(id)); }
            });
            ready = true;
        }
        String reply = waiting;
        waiting = null;
        if (reply != null) say(reply);
    }

    private void finish(String id) {
        if (id != null && !id.equals(utterance)) return;
        utterance = null;
        Runnable action = completed;
        completed = null;
        if (action != null) action.run();
    }

    void stop() {
        local.stop();
        waiting = null;
        completed = null;
        utterance = null;
        if (engine != null) engine.stop();
    }

    void close() {
        local.close();
        stop();
        if (engine != null) engine.shutdown();
        engine = null;
    }
}
