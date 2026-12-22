package app.opportunitydesk;

import android.content.res.AssetManager;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import com.k2fsa.sherpa.onnx.GenerationConfig;
import com.k2fsa.sherpa.onnx.OfflineTts;
import com.k2fsa.sherpa.onnx.OfflineTtsConfig;
import java.io.*;
import java.util.Collections;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;

/** Serializes native model use. No text, speech, or user identifiers leave the phone. */
final class LocalVoice {
    private final java.util.concurrent.ExecutorService worker = Executors.newSingleThreadExecutor();
    private final AtomicInteger generation = new AtomicInteger();
    private OfflineTts model;
    private ReplyLanguage language;
    private final android.app.Activity activity;

    LocalVoice(android.app.Activity activity) { this.activity = activity; }

    private static void copy(AssetManager assets, String path, File target) throws IOException {
        String[] files = assets.list(path);
        if (files == null) throw new IOException();
        if (files.length > 0) {
            if (!target.isDirectory() && !target.mkdirs()) throw new IOException();
            for (String name : files) copy(assets, path + "/" + name, new File(target, name));
        } else {
            try (var in = assets.open(path); var out = new FileOutputStream(target)) {
                byte[] bytes = new byte[65536];
                int n;
                while ((n = in.read(bytes)) > 0) out.write(bytes, 0, n);
            }
        }
    }

    private void prepare() throws IOException {
        if (model != null) return;
        var assets = activity.getAssets();
        language = new ReplyLanguage(assets.open("hinglish.tsv"));
        File dir = new File(activity.getNoBackupFilesDir(), "kokoro-v1-54");
        File marker = new File(dir, "ready");
        if (!marker.exists()) {
            copy(assets, "kokoro", dir);
            if (!marker.createNewFile() && !marker.exists()) throw new IOException();
        }
        var config = new OfflineTtsConfig();
        config.getModel().setNumThreads(2);
        var kokoro = config.getModel().getKokoro();
        String root = dir.getAbsolutePath() + "/";
        kokoro.setModel(root + "model.int8.onnx");
        kokoro.setVoices(root + "voices.bin");
        kokoro.setTokens(root + "tokens.txt");
        kokoro.setDataDir(root + "espeak-ng-data");
        kokoro.setLang("en-us");
        model = new OfflineTts(null, config);
    }

    void speak(String text, Runnable done, Runnable fallback) {
        int id = generation.incrementAndGet();
        worker.execute(() -> {
            if (generation.get() != id) return;
            boolean started = false;
            try {
                prepare();
                for (var part : language.split(text)) {
                    if (generation.get() != id) return;
                    var request = new GenerationConfig();
                    request.setSid(part.hindi() ? 32 : 3);
                    request.setSpeed(.98f);
                    request.setExtra(Collections.singletonMap("lang", part.hindi() ? "hi" : "en-us"));
                    var audio = model.generateWithConfig(part.text(), request);
                    if (generation.get() != id) return;
                    float[] samples = audio.getSamples();
                    if (samples.length == 0) throw new IOException();
                    var track = new AudioTrack.Builder()
                        .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                        .setAudioFormat(new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                            .setSampleRate(audio.getSampleRate()).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                        .setBufferSizeInBytes(samples.length * 4).setTransferMode(AudioTrack.MODE_STATIC).build();
                    try {
                        if (track.write(samples, 0, samples.length, AudioTrack.WRITE_BLOCKING) != samples.length) throw new IOException();
                        if (generation.get() != id) return;
                        track.play();
                        started = true;
                        long deadline = android.os.SystemClock.elapsedRealtime() + 1500L + 1000L * samples.length / audio.getSampleRate();
                        while (generation.get() == id && track.getPlaybackHeadPosition() < samples.length
                            && android.os.SystemClock.elapsedRealtime() < deadline) Thread.sleep(25);
                    } finally { track.release(); }
                }
            } catch (Exception | LinkageError ignored) { /* Fall back locally if synthesis was unavailable. */ }
            Runnable callback = started ? done : fallback;
            activity.runOnUiThread(() -> { if (generation.get() == id && !activity.isDestroyed()) callback.run(); });
        });
    }

    void stop() { generation.incrementAndGet(); }
    void close() {
        stop();
        worker.execute(() -> { if (model != null) model.release(); });
        worker.shutdown();
    }
}
