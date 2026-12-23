package app.opportunitydesk;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.DatePickerDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.provider.CalendarContract;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.View;
import android.view.Gravity;
import android.view.WindowInsets;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneId;
import java.time.Instant;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

public final class MainActivity extends Activity {
    private static final int PAPER = 0xfff4f1f8;
    private static final int INK = 0xff282138;
    private static final int MUTED = 0xff62576f;
    private static final int ACCENT = 0xff5b3fa3;
    private static final int TINT = 0xffece5fa;
    private static final int BORDER = 0xffded6e8;
    private static final int STUDIO = 0xff161222;
    private static final int STUDIO_END = 0xff32234e;
    private static final int STUDIO_TEXT = 0xffded5f5;
    private static final int CORE_LIGHT = 0xffd3bfff;
    private static final Pattern URL = Pattern.compile("https?://[^\\s<>]+", Pattern.CASE_INSENSITIVE);
    private static final String[] TABS = {"Today", "Saved", "Goals", "Check-in"};
    private static final String[] TYPES = {"Hackathon", "Internship", "Scholarship", "Other"};
    private static final String[] STATES = {"Considering", "Committed", "Passed", "Finished"};
    private static final String[] ELIGIBILITY = {"Not checked", "Eligible", "Ineligible"};
    private static final int SCAN_ENGLISH_IMAGE = 16;
    private static final int SCAN_HINDI_IMAGE = 17;
    private static final int LINK_VOICE_NOTES = 18;
    private final List<JSONObject> opportunities = new ArrayList<>();
    private final List<JSONObject> goals = new ArrayList<>();
    private final List<JSONObject> checkIns = new ArrayList<>();
    private final List<JSONObject> radarSources = new ArrayList<>();
    private final List<JSONObject> sessions = new ArrayList<>();
    private final List<JSONObject> targets = new ArrayList<>();
    private final List<JSONObject> focus = new ArrayList<>();
    private LinearLayout page;
    private AppUpdate availableUpdate;
    private boolean checkingUpdate;
    private boolean scanningImage;
    private long nextUpdateCheck;
    private ScrollView pageScroll;
    private int renderedTab = -1;
    private int tab;
    private int freeMinutes = 30;
    private Runnable afterCalendarPermission;
    private boolean handoffMood;
    private static final java.util.concurrent.atomic.AtomicBoolean PUBLISHING_PLAN = new java.util.concurrent.atomic.AtomicBoolean();
    private final VoiceOutput voice = new VoiceOutput(this);
    private final VoiceInput microphone = new VoiceInput(this);
    private final OwnerVoice ownerVoice = new OwnerVoice(this);
    private AlertDialog enrollmentDialog;
    private java.util.function.Consumer<Boolean> microphonePermission;
    private java.util.function.Consumer<String> phoneSpeechResult;
    private boolean phoneSpeechTest;
    private Runnable interruptSpeech;
    private boolean watchingCalendar;
    private final android.os.Handler syncHandler = new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable syncTick = this::syncAccount;
    private boolean accountForeground;
    private boolean accountBusy;
    private boolean watchingNetwork;
    private final Runnable reconnect = () -> {
        if (accountForeground && !isDestroyed()) syncAccount();
    };
    private final android.net.ConnectivityManager.NetworkCallback networkChanges =
        new android.net.ConnectivityManager.NetworkCallback() {
            @Override public void onAvailable(android.net.Network network) {
                syncHandler.removeCallbacks(reconnect);
                syncHandler.postDelayed(reconnect, 1500);
            }
        };
    private volatile int accountGeneration;
    private String accountStatus = "Ready to sync.";
    private String lastMacSessions = "";
    private final android.database.ContentObserver calendarObserver = new android.database.ContentObserver(
        new android.os.Handler(android.os.Looper.getMainLooper())) {
        @Override public void onChange(boolean selfChange) {
            if (tab == 0) render();
        }
    };

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        load("opportunities", opportunities);
        load("goals", goals);
        load("checkIns", checkIns);
        load("radarSources", radarSources);
        load("sessions", sessions);
        load("targets", targets);
        load("focus", focus);
        phoneSpeechTest = state != null && state.getBoolean("phoneSpeechTest");
        for (JSONObject item : opportunities) if (item.optString("id").isEmpty()) DeskData.touch(item);
        for (JSONObject goal : goals) if (goal.optString("id").isEmpty()) DeskData.touch(goal);
        save("opportunities", opportunities);
        save("goals", goals);
        RadarJob.schedule(this);
        CalendarFocus.schedule(this);
        tab = state == null ? 0 : state.getInt("tab");
        freeMinutes = state == null ? 30 : state.getInt("minutes", 30);
        handoffMood = state != null && state.getBoolean("handoffMood");
        render();
        if (state == null) handleLaunch(getIntent());
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putInt("tab", tab);
        state.putInt("minutes", freeMinutes);
        state.putBoolean("handoffMood", handoffMood);
        state.putBoolean("phoneSpeechTest", phoneSpeechTest);
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleLaunch(intent);
    }

    @Override protected void onDestroy() {
        microphone.cancel();
        ownerVoice.close();
        voice.close();
        super.onDestroy();
    }

    @Override protected void onStop() {
        accountForeground = false;
        if (watchingNetwork) {
            getSystemService(android.net.ConnectivityManager.class).unregisterNetworkCallback(networkChanges);
            watchingNetwork = false;
        }
        syncHandler.removeCallbacks(reconnect);
        syncHandler.removeCallbacks(syncTick);
        if (interruptSpeech != null) interruptSpeech.run();
        if (enrollmentDialog != null) enrollmentDialog.dismiss();
        ownerVoice.cancel();
        voice.stop();
        if (watchingCalendar) {
            getContentResolver().unregisterContentObserver(calendarObserver);
            watchingCalendar = false;
        }
        super.onStop();
    }

    @Override protected void onResume() {
        super.onResume();
        accountForeground = true;
        if (!watchingNetwork) {
            try {
                getSystemService(android.net.ConnectivityManager.class).registerDefaultNetworkCallback(networkChanges);
                watchingNetwork = true;
            } catch (RuntimeException unavailable) { /* Periodic sync remains available. */ }
        }
        syncAccount();
        watchCalendar();
        if (tab == 0) render();
        checkForUpdate();
        if (!VoiceNotes.folder(this).isEmpty()) VoiceNotes.refresh(this, success -> {});
    }

    private void checkForUpdate() {
        long now = android.os.SystemClock.elapsedRealtime();
        if (checkingUpdate || now < nextUpdateCheck) return;
        checkingUpdate = true;
        nextUpdateCheck = now + 5 * 60_000L;
        new Thread(() -> {
            try {
                String installed = getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
                var update = AppUpdate.check(installed);
                runOnUiThread(() -> {
                    if (isDestroyed() || isFinishing()) return;
                    nextUpdateCheck = android.os.SystemClock.elapsedRealtime() + 60 * 60_000L;
                    if (java.util.Objects.equals(availableUpdate, update)) return;
                    availableUpdate = update;
                    if (tab == 0) render();
                });
            } catch (java.io.IOException | JSONException | PackageManager.NameNotFoundException ignored) {
                // Checking is optional. A connectivity failure doesn't interrupt the planner.
            } finally {
                runOnUiThread(() -> checkingUpdate = false);
            }
        }, "desk-update-check").start();
    }

    private void watchCalendar() {
        if (watchingCalendar || checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) return;
        try {
            getContentResolver().registerContentObserver(CalendarContract.CONTENT_URI, true, calendarObserver);
            watchingCalendar = true;
        } catch (SecurityException ignored) {
            // Opening Today still checks the calendar whenever access is available.
        }
    }

    private void setCalendarAlerts(boolean enabled) {
        if (enabled && checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
            afterCalendarPermission = () -> setCalendarAlerts(true);
            requestPermissions(new String[]{Manifest.permission.READ_CALENDAR}, 1);
            return;
        }
        if (enabled && android.os.Build.VERSION.SDK_INT >= 33
            && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 4);
            return;
        }
        getPreferences(MODE_PRIVATE).edit().putBoolean("focusAlerts", enabled).apply();
        CalendarFocus.schedule(this);
        render();
    }

    private void handleLaunch(Intent intent) {
        if (CalendarFocus.OPEN.equals(intent.getAction())) {
            tab = 0;
            render();
            showCalendarConflicts();
        } else if (ReminderReceiver.OPEN.equals(intent.getAction())) {
            opportunities.stream().filter(item -> item.optString("id").equals(intent.getStringExtra("id")))
                .findFirst().ifPresent(this::opportunityDetails);
        } else openShare(intent);
    }

    private void openShare(Intent intent) {
        if (!Intent.ACTION_SEND.equals(intent.getAction())) return;
        CharSequence extra = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
        if (extra != null) {
            String shared = extra.toString();
            var match = URL.matcher(shared);
            String link = match.find() ? match.group().replaceFirst("[).,;!?]+$", "") : "";
            String title = intent.getStringExtra(Intent.EXTRA_SUBJECT);
            if (title == null) title = shared.replace(link, "").trim();
            if (title.trim().isEmpty()) title = Uri.parse(link).getHost();
            var capture = pendingCapture();
            if (capture != null && !link.isEmpty()) opportunityDraft(capture, link, null);
            else opportunityForm(null, title == null ? "" : title, link);
        }
    }

    private void load(String key, List<JSONObject> list) {
        try {
            JSONArray saved = new JSONArray(getPreferences(MODE_PRIVATE).getString(key, "[]"));
            for (int i = 0; i < saved.length(); i++) list.add(saved.getJSONObject(i));
        } catch (JSONException ignored) {
            Toast.makeText(this, "Some saved entries could not be read.", Toast.LENGTH_LONG).show();
        }
    }

    private void save(String key, List<JSONObject> list) {
        getPreferences(MODE_PRIVATE).edit().putString(key, new JSONArray(list).toString()).apply();
        if (key.equals("opportunities")) ReminderReceiver.update(this, false);
    }

    private static void put(JSONObject entry, String key, Object value) {
        try {
            entry.put(key, value);
        } catch (JSONException error) {
            throw new IllegalArgumentException(key, error);
        }
    }

    private void render() {
        int scrollY = pageScroll != null && tab == renderedTab ? pageScroll.getScrollY() : 0;
        renderedTab = tab;
        LinearLayout root = column();
        root.setBackgroundColor(PAPER);
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                var bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                view.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            }
            return insets;
        });
        root.addView(masthead());
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setClipToPadding(false);
        pageScroll = scroll;
        page = column();
        page.setPadding(dp(20), dp(12), dp(20), dp(24));
        scroll.addView(page);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        LinearLayout nav = new LinearLayout(this);
        nav.setBackgroundColor(Color.WHITE);
        nav.setPadding(dp(12), dp(7), dp(12), dp(7));
        var glyphs = new DeskIcon.Glyph[]{DeskIcon.Glyph.TODAY, DeskIcon.Glyph.SAVED,
            DeskIcon.Glyph.GOALS, DeskIcon.Glyph.CHECK_IN};
        for (int i = 0; i < TABS.length; i++) {
            int destination = i;
            Button item = button(TABS[i], false, () -> {
                tab = destination;
                render();
            });
            item.setSelected(i == tab);
            int color = i == tab ? ACCENT : MUTED;
            item.setTextColor(color);
            item.setTextSize(12);
            item.setCompoundDrawablesWithIntrinsicBounds(null, icon(glyphs[i], 19, color), null, null);
            item.setCompoundDrawablePadding(dp(4));
            item.setBackground(pressable(i == tab ? TINT : Color.WHITE, 14, 0));
            item.setPadding(dp(3), dp(8), dp(3), dp(7));
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, -2, 1);
            params.setMargins(dp(3), 0, dp(3), 0);
            nav.addView(item, params);
        }
        var divider = new View(this);
        divider.setBackgroundColor(BORDER);
        root.addView(divider, new LinearLayout.LayoutParams(-1, dp(1)));
        root.addView(nav);
        setContentView(root);
        switch (tab) {
            case 1 -> showSaved();
            case 2 -> showGoals();
            case 3 -> showCheckIn();
            default -> showToday();
        }
        if (scrollY > 0) scroll.post(() -> scroll.scrollTo(0, scrollY));
    }

    private LinearLayout masthead() {
        var header = new LinearLayout(this);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(dp(20), dp(7), dp(16), dp(3));
        var mark = new android.widget.ImageView(this);
        mark.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        mark.setImageDrawable(icon(DeskIcon.Glyph.CORE, 22, CORE_LIGHT));
        mark.setScaleType(android.widget.ImageView.ScaleType.CENTER);
        mark.setBackground(surface(STUDIO, 12, 0));
        header.addView(mark, new LinearLayout.LayoutParams(dp(36), dp(36)));
        var name = new TextView(this);
        name.setText(R.string.app_name);
        name.setTextColor(INK);
        name.setTextSize(16);
        name.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        var nameLayout = new LinearLayout.LayoutParams(0, -2, 1);
        nameLayout.leftMargin = dp(10);
        header.addView(name, nameLayout);
        var settings = new android.widget.ImageButton(this);
        settings.setContentDescription(getString(R.string.desk_settings));
        settings.setImageDrawable(icon(DeskIcon.Glyph.SETTINGS, 21, ACCENT));
        settings.setScaleType(android.widget.ImageView.ScaleType.CENTER);
        settings.setBackground(pressable(Color.WHITE, 14, BORDER));
        settings.setOnClickListener(view -> showDeskSettings());
        header.addView(settings, new LinearLayout.LayoutParams(dp(48), dp(48)));
        return header;
    }

    private void showDeskSettings() {
        boolean alerts = getPreferences(MODE_PRIVATE).getBoolean("focusAlerts", false);
        String[] options = {"Voice setup", "Work list", "Assistant preferences", "Connect phone / laptop", "Remote laptop",
            alerts ? "Turn off calendar conflict alerts" : "Enable calendar conflict alerts"};
        Runnable[] actions = {this::showVoiceSetup, () -> showWorkList("", false), this::showPreferences,
            this::showHandoff, this::showRemoteLaptop, () -> setCalendarAlerts(!alerts)};
        new AlertDialog.Builder(this).setTitle(R.string.desk_settings).setItems(options, (dialog, which) -> actions[which].run())
            .setNegativeButton("Close", null).show();
    }

    private void showToday() {
        var now = ZonedDateTime.now();
        heading("Today", now.format(DateTimeFormatter.ofPattern("EEEE, d MMMM")));
        var update = availableUpdate;
        if (update != null) {
            var banner = card(page, TINT);
            addText(banner, getString(R.string.update_available, update.version()), 18, INK, true);
            addButton(banner, getString(R.string.download_update), true,
                () -> launch(new Intent(Intent.ACTION_VIEW, Uri.parse(update.downloadUrl()))));
        }
        addAssistantPanel();
        showActiveSession();
        var conflicts = calendarConflicts(now);
        if (!conflicts.isEmpty()) {
            var warning = card(page, TINT);
            addText(warning, conflicts.size() + (conflicts.size() == 1 ? " focus block overlaps your calendar."
                : " focus blocks overlap your calendar."), 16, INK, true);
            addButton(warning, "Review replacement times", false, this::showCalendarConflicts);
        }
        opportunities.stream().filter(this::active).filter(item -> missedPrep(item) > 0).findFirst().ifPresent(item -> {
            var alert = card(page, TINT);
            addText(alert, "Prep plan slipped", 18, INK, true);
            addText(alert, item.optString("title") + " has a prep block with no progress logged.", 15, MUTED, false);
            addButton(alert, "Review deadline rescue", false, () -> showDeadlineRescue(item));
        });
        section(page, "Targets and progress");
        var metrics = new LinearLayout(this);
        metrics.setBaselineAligned(false);
        metrics.setOrientation(roomForCompactColumns() ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        addTargetTile(metrics, now, false);
        addTargetTile(metrics, now, true);
        page.addView(metrics);

        var planning = card(page, Color.WHITE);
        addText(planning, "Planning", 20, INK, true);
        var shortcuts = actionRow(planning);
        addCompactAction(shortcuts, "Plan my day", DeskIcon.Glyph.TODAY, this::showDailyPlan);
        addCompactAction(shortcuts, "Next 7 days", DeskIcon.Glyph.WEEK, this::showWeek);
        addCompactAction(planning, "Workload manager", DeskIcon.Glyph.GOALS, this::showWorkload);
        addCompactAction(planning, "Deadline rescue", DeskIcon.Glyph.CLOCK, this::chooseDeadlineRescue);
        addCompactAction(planning, "Work list", DeskIcon.Glyph.SAVED, () -> showWorkList("", false));
        addCompactAction(planning, "Scan image", DeskIcon.Glyph.SCAN, this::pickScanLanguage);
        if (!focus.isEmpty()) addCompactAction(planning, "Tracked focus blocks", DeskIcon.Glyph.GOALS, this::showFocusBlocks);

        JSONObject latest = todayCheckIn();
        int energy = latest == null ? 3 : latest.optInt("energy", 3);
        section(page, "Next step");
        var controls = actionRow(page);
        addCompactAction(controls, "Time · " + freeMinutes + " min", DeskIcon.Glyph.CLOCK, this::chooseFreeTime);
        addCompactAction(controls, latest == null ? "Check in" : "Energy · " + energy + "/5",
            DeskIcon.Glyph.CHECK_IN, () -> { tab = 3; render(); });
        JSONObject choice = suggestedOpportunity();
        if (choice == null) {
            LinearLayout card = card(page, TINT);
            addText(card, "Make room for an opportunity", 23, INK, true);
            addText(card, "Share a link from another app or save one here to get a prep checklist.", 16, MUTED, false);
            addButton(card, "Save an opportunity", true, () -> opportunityForm(null, "", ""));
        } else {
            Planner.Step next = nextStep(choice);
            Planner.Step recommendation = Planner.fit(next, freeMinutes, energy);
            LinearLayout card = card(page, TINT);
            addText(card, choice.optString("title"), 24, INK, true);
            addText(card, recommendation.label() + " · " + recommendation.minutes() + " min", 17, INK, false);
            addText(card, deadlineLabel(choice), 14, MUTED, false);
            addButton(card, "Find calendar time", true, () -> planBlock(choice.optString("title"), cutoff(choice), recommendation));
            addButton(card, "Start " + recommendation.minutes() + "-minute prep", false,
                () -> startSession(choice, next, recommendation, false));
            addButton(card, "Open prep checklist", false, () -> opportunityDetails(choice));
        }
        var goal = goals.stream().filter(item -> !item.optBoolean("done")).findFirst().orElse(null);
        if (goal != null) {
            section(page, "Weekly goal");
            LinearLayout card = card(page, Color.WHITE);
            addText(card, goal.optString("title"), 19, INK, true);
            addText(card, goal.optString("week"), 16, MUTED, false);
            Planner.Step next = goalStep(goal);
            Planner.Step step = Planner.fit(next, freeMinutes, energy);
            addButton(card, "Plan a work session", false, () -> planBlock(goal.optString("title"), null, step));
            addButton(card, "Start " + step.minutes() + "-minute session", false, () -> startSession(goal, next, step, true));
        }
    }

    private void addAssistantPanel() {
        var panel = card(page, STUDIO);
        panel.setBackground(assistantSurface());
        var top = new LinearLayout(this);
        top.setGravity(Gravity.CENTER_VERTICAL);
        var copy = column();
        addText(copy, "Juno", 29, Color.WHITE, true);
        addText(copy, "Ask about your schedule, priorities, or focus time.", 15, STUDIO_TEXT, false);
        top.addView(copy, new LinearLayout.LayoutParams(0, -2, 1));
        addAssistantCore(top);
        panel.addView(top);
        var actions = actionRow(panel, roomForCompactColumns());
        var talk = button("Talk to Juno", true, () -> showAssistant("", false));
        talk.setTextColor(STUDIO);
        talk.setBackground(pressable(CORE_LIGHT, 13, 0));
        talk.setPadding(dp(6), dp(8), dp(6), dp(8));
        addAction(actions, talk);
        var morning = button("Start my day", false, this::showMorning);
        morning.setTextColor(Color.WHITE);
        morning.setBackground(pressable(0x18ffffff, 13, 0x62ffffff));
        morning.setPadding(dp(6), dp(8), dp(6), dp(8));
        addAction(actions, morning);
    }

    private GradientDrawable assistantSurface() {
        var gradient = new GradientDrawable(GradientDrawable.Orientation.TL_BR, new int[]{STUDIO, STUDIO_END});
        gradient.setCornerRadius(dp(20));
        gradient.setStroke(dp(1), 0xff5d497d);
        return gradient;
    }

    private AssistantCoreView addAssistantCore(LinearLayout row) {
        var symbol = new AssistantCoreView(this);
        symbol.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        var params = new LinearLayout.LayoutParams(dp(78), dp(78));
        params.leftMargin = dp(12);
        row.addView(symbol, params);
        return symbol;
    }

    private void addTargetTile(LinearLayout group, ZonedDateTime now, boolean weekly) {
        var period = Progress.period(now.toLocalDate(), now.getZone(), weekly);
        var target = targetFor(period);
        if (target != null) period = targetPeriod(target);
        int minutes = target == null ? 0 : target.optInt("minutes");
        long seconds = loggedSeconds(period);
        String label = weekly ? "This week" : "Today";
        String total = minutes == 0 ? Math.round(seconds / 60.0) + " min" :
            Math.round(seconds / 60.0) + " / " + minutes + " min";
        String detail = minutes == 0 ? "Set a target" : Progress.percent(seconds, minutes) + "% of target";
        var tile = column();
        tile.setPadding(dp(13), dp(9), dp(13), dp(9));
        tile.setBackground(pressable(Color.WHITE, 17, BORDER));
        tile.setFocusable(true);
        tile.setContentDescription(label + ", " + total + ", " + detail);
        tile.setOnClickListener(view -> showTargets());
        addText(tile, label, 13, MUTED, true).setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        addText(tile, total, 20, INK, true).setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        if (minutes > 0) {
            var progress = new android.widget.ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
            progress.setProgress(Math.min(100, Progress.percent(seconds, minutes)));
            progress.setProgressTintList(ColorStateList.valueOf(ACCENT));
            progress.setProgressBackgroundTintList(ColorStateList.valueOf(TINT));
            progress.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            tile.addView(progress, new LinearLayout.LayoutParams(-1, dp(8)));
        }
        addText(tile, detail, 13, ACCENT, true).setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        addAction(group, tile);
    }

    private void chooseFreeTime() {
        String[] options = {"15 minutes", "30 minutes", "60 minutes", "120 minutes"};
        int[] values = {15, 30, 60, 120};
        new AlertDialog.Builder(this).setTitle("How much time do you have?")
            .setItems(options, (dialog, which) -> { freeMinutes = values[which]; render(); }).show();
    }

    private void showSaved() {
        heading("Opportunities", "Keep deadlines and your next prep step together.");
        addButton(page, "Save an opportunity", true, () -> opportunityForm(null, "", ""));
        if (pendingCapture() != null) addButton(page, "Continue opportunity draft", false,
            () -> showAssistant("Show my opportunity draft", true));
        var tools = card(page, Color.WHITE);
        addText(tools, "Tools", 19, INK, true);
        addCompactAction(tools, "Compare opportunities", DeskIcon.Glyph.GOALS, this::chooseComparison);
        addCompactAction(tools, "Voice notes", DeskIcon.Glyph.MIC, this::showAssistantNotes);
        long unread = radarSources.stream().filter(source -> RadarJob.result(this, source.optString("id")).optBoolean("changed")).count();
        addCompactAction(tools, unread == 0 ? "Opportunity radar" : "Opportunity radar · " + unread + " changed",
            DeskIcon.Glyph.SPARK, this::showRadar);
        boolean reminders = getPreferences(MODE_PRIVATE).getBoolean("reminders", false);
        addCompactAction(tools, reminders ? "Turn off deadline reminders" : "Enable deadline reminders", DeskIcon.Glyph.CLOCK,
            () -> setReminders(!reminders));
        section(page, "Saved opportunities");
        if (opportunities.isEmpty()) addText(page, "Save an opportunity or share a link to get started.", 16, MUTED, false);
        for (JSONObject entry : opportunities) {
            LinearLayout card = card(page, Color.WHITE);
            addText(card, entry.optString("type") + " · " + entry.optString("state"), 13, ACCENT, true);
            addText(card, entry.optString("title"), 22, INK, true);
            addText(card, deadlineLabel(entry), 15, MUTED, false);
            addButton(card, "View prep", false, () -> opportunityDetails(entry));
        }
    }

    private Planner.Hours planningHours() {
        var prefs = getPreferences(MODE_PRIVATE);
        return new Planner.Hours(prefs.getBoolean("weeknightsBusy", false), prefs.getBoolean("weekendsBusy", false));
    }

    private String preferredTopics() {
        return getPreferences(MODE_PRIVATE).getString("preferredTopics", "");
    }

    private void showPreferences() {
        var form = dialogBody();
        var hours = planningHours();
        EditText topics = field(form, "Skills and topics to prioritize, separated by commas", preferredTopics());
        var weeknights = new android.widget.CheckBox(this);
        weeknights.setText(R.string.busy_weeknights);
        weeknights.setChecked(hours.weeknightsBusy());
        form.addView(weeknights);
        var weekends = new android.widget.CheckBox(this);
        weekends.setText(R.string.busy_weekends);
        weekends.setChecked(hours.weekendsBusy());
        form.addView(weekends);
        addText(form, "These preferences stay on your phone and affect opportunity rankings and suggested prep blocks.", 15, MUTED, false);
        AlertDialog dialog = formDialog("Assistant preferences", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (value(topics).length() > 800) {
                topics.setError("Keep your topics under 800 characters.");
                return;
            }
            getPreferences(MODE_PRIVATE).edit().putString("preferredTopics", value(topics))
                .putBoolean("weeknightsBusy", weeknights.isChecked()).putBoolean("weekendsBusy", weekends.isChecked()).apply();
            dialog.dismiss();
            render();
        });
    }

    private AssistantReply rememberPreference(OpportunityAdvice.PreferenceChange change) {
        var edit = getPreferences(MODE_PRIVATE).edit();
        String answer;
        if (change.weeknightsBusy() != null) {
            edit.putBoolean("weeknightsBusy", change.weeknightsBusy());
            answer = change.weeknightsBusy() ? "I’ll avoid weekday prep blocks after 5 PM." : "I’ll include weekday evenings when looking for prep time.";
        } else if (change.weekendsBusy() != null) {
            edit.putBoolean("weekendsBusy", change.weekendsBusy());
            answer = change.weekendsBusy() ? "I’ll avoid weekend prep blocks." : "I’ll include weekends when looking for prep time.";
        } else {
            String topic = change.topic();
            String existing = preferredTopics();
            boolean present = java.util.Arrays.stream(existing.split(",")).anyMatch(item -> item.trim().equalsIgnoreCase(topic));
            String updated = existing.isEmpty() ? topic : existing + ", " + topic;
            if (!present && updated.length() > 800) {
                return new AssistantReply("Your preferences are full. Edit your topic list to make room.",
                    "Edit preferences", this::showPreferences);
            }
            if (!present) edit.putString("preferredTopics", updated);
            answer = "I’ll prioritize opportunities that match " + topic + ".";
        }
        edit.apply();
        return new AssistantReply(answer, "View preferences", this::showPreferences);
    }

    private EditText minuteField(LinearLayout form, String label, int minutes) {
        EditText input = field(form, label, minutes > 0 ? Integer.toString(minutes) : "");
        input.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);
        return input;
    }

    private int minutesValue(EditText input, int max) {
        String minutes = value(input);
        if (minutes.isEmpty()) return 0;
        try {
            int number = Integer.parseInt(minutes);
            if (number >= 1 && number <= max) return number;
        } catch (NumberFormatException ignored) {}
        input.setError("Enter minutes from 1 to " + max);
        return -1;
    }

    private List<OpportunityAdvice.Task> remainingPrep(JSONObject item) {
        List<Planner.Step> steps = Planner.steps(item.optString("type"));
        int done = completed(item);
        int anchor = Math.max(0, Math.min(done, item.optInt("prepEstimateAt")));
        int estimate = item.optInt("prepEstimate");
        var remaining = new ArrayList<OpportunityAdvice.Task>();
        for (int i = done; i < steps.size(); i++) {
            var step = estimate(item.optString("type"), steps.get(i));
            if (estimate > 0) {
                int count = steps.size() - anchor;
                int duration = Math.max(5, estimate / count + (i - anchor < estimate % count ? 1 : 0));
                step = new Planner.Step(step.label(), duration);
            }
            remaining.add(new OpportunityAdvice.Task(i, step));
        }
        return remaining;
    }

    private List<Planner.Busy> readCalendar(ZonedDateTime now) {
        return focusBusy(now, "");
    }

    private java.util.Set<String> protectedDays() {
        return new java.util.HashSet<>(getPreferences(MODE_PRIVATE).getStringSet("protectedDays", java.util.Collections.emptySet()));
    }

    private void saveProtection(LocalDate date, boolean protect) {
        var days = protectedDays();
        days.removeIf(day -> day.compareTo(LocalDate.now().toString()) < 0);
        if (protect) days.add(date.toString());
        else days.remove(date.toString());
        getPreferences(MODE_PRIVATE).edit().putStringSet("protectedDays", days).apply();
    }

    private List<Planner.Busy> focusBusy(ZonedDateTime now, String excluding) {
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) return null;
        var busy = calendarBusy(now);
        if (busy == null) return null;
        for (String value : protectedDays()) {
            var day = LocalDate.parse(value);
            busy.add(new Planner.Busy(day.atStartOfDay(now.getZone()).toInstant(),
                day.plusDays(1).atStartOfDay(now.getZone()).toInstant()));
        }
        for (var row : focus) {
            if (row.optString("id").equals(excluding) || row.optLong("doneAt") > 0 || row.optLong("end") <= now.toInstant().toEpochMilli()) continue;
            busy.add(new Planner.Busy(Instant.ofEpochMilli(row.optLong("start")), Instant.ofEpochMilli(row.optLong("end"))));
        }
        return busy;
    }

    private OpportunityAdvice.Candidate adviceCandidate(JSONObject item, ZonedDateTime now) {
        var eligibility = switch (item.optString("eligibility")) {
            case "Eligible" -> OpportunityAdvice.Eligibility.ELIGIBLE;
            case "Ineligible" -> OpportunityAdvice.Eligibility.INELIGIBLE;
            default -> OpportunityAdvice.Eligibility.UNKNOWN;
        };
        var remaining = remainingPrep(item);
        var eventDate = Deadlines.get(item, Deadlines.Kind.EVENT);
        var due = Deadlines.get(item, Deadlines.Kind.REGISTRATION);
        if (due == null) due = Deadlines.get(item, Deadlines.Kind.SUBMISSION);
        if (due == null) due = eventDate;
        if (remaining.isEmpty()) due = null;
        boolean passed = due != null && !due.at().isAfter(now);
        Instant cutoff = due == null ? null : (due.time() == null ? due.day().atStartOfDay(due.zone()) : due.at()).toInstant();
        Planner.Busy event = null;
        int eventMinutes = item.optInt("eventMinutes");
        boolean eventUnconfirmed = "Hackathon".equals(item.optString("type"));
        if (eventDate != null) {
            eventUnconfirmed = true;
            if (eventDate.time() != null && eventMinutes > 0 && eventMinutes <= 10080) {
                var start = eventDate.at();
                var end = start.plusMinutes(eventMinutes);
                boolean withinCalendar = !end.isAfter(now.plusDays(7)) && end.isAfter(now);
                if (withinCalendar) {
                    event = new Planner.Busy(start.toInstant(), end.toInstant());
                    eventUnconfirmed = false;
                }
            }
        }
        JSONObject goal = selectedWeeklyGoal();
        String focus = goal == null ? "" : goal.optString("title") + " " + goal.optString("month") + " " + goal.optString("week");
        String text = item.optString("title") + " " + item.optString("type") + " " + item.optString("topics");
        return new OpportunityAdvice.Candidate(item.optString("id"), item.optString("title"), eligibility,
            OpportunityAdvice.matches(text, preferredTopics(), focus), cutoff, passed, due == null && !remaining.isEmpty() || due != null && due.time() == null,
            item.optBoolean("sourceChecked"), event, eventUnconfirmed, remaining, item.optString("state").equals("Committed"));
    }

    private List<OpportunityAdvice.Ranking> rankings(List<JSONObject> items, ZonedDateTime now, List<Planner.Busy> busy) {
        var candidates = new ArrayList<OpportunityAdvice.Candidate>();
        for (JSONObject item : items) candidates.add(adviceCandidate(item, now));
        return OpportunityAdvice.rank(candidates, now, busy, planningHours());
    }

    private List<JSONObject> activeOpportunities() {
        var items = new ArrayList<JSONObject>();
        for (JSONObject item : opportunities) if (active(item)) items.add(item);
        return items;
    }

    private void chooseComparison() {
        List<JSONObject> items = activeOpportunities();
        if (items.isEmpty()) {
            new AlertDialog.Builder(this).setTitle("Compare opportunities").setMessage("Save at least one opportunity first.")
                .setPositiveButton("Save one", (dialog, which) -> opportunityForm(null, "", ""))
                .setNegativeButton("Close", null).show();
            return;
        }
        String[] names = items.stream().map(item -> item.optString("title")).toArray(String[]::new);
        boolean[] selected = new boolean[items.size()];
        for (int i = 0; i < Math.min(items.size(), 3); i++) selected[i] = true;
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Choose up to 5 opportunities")
            .setMultiChoiceItems(names, selected, (box, which, checked) -> selected[which] = checked)
            .setPositiveButton("Compare", null).setNegativeButton("Cancel", null).show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            var chosen = new ArrayList<JSONObject>();
            for (int i = 0; i < selected.length; i++) if (selected[i]) chosen.add(items.get(i));
            if (chosen.isEmpty() || chosen.size() > 5) {
                Toast.makeText(this, "Choose one to five opportunities.", Toast.LENGTH_SHORT).show();
                return;
            }
            dialog.dismiss();
            showComparison(chosen);
        });
    }

    private String rankingSummary(List<OpportunityAdvice.Ranking> rows) {
        var top = rows.stream().filter(row -> !row.blocked() && row.fit() != OpportunityAdvice.Fit.TOO_TIGHT).findFirst().orElse(null);
        if (top == null) return "None of these currently looks like a good fit. Check the conflicts or run Deadline rescue.";
        String match = top.candidate().matches().isEmpty() ? "" : " It matches " + String.join(", ", top.candidate().matches()) + ".";
        return (top.tentative() ? "Tentative choice: " : "My pick: ") + top.candidate().title() + "." + match
            + (top.tentative() ? " Review the unchecked details before committing." : " The saved requirements and calendar look workable.");
    }

    private void addCalendarAccess(LinearLayout target, AlertDialog owner, Runnable reopen) {
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED) return;
        addButton(target, "Check my calendar", false, () -> {
            owner.dismiss();
            afterCalendarPermission = reopen;
            requestPermissions(new String[]{Manifest.permission.READ_CALENDAR}, 1);
        });
    }

    private void showComparison(List<JSONObject> items) {
        ZonedDateTime now = ZonedDateTime.now();
        var busy = readCalendar(now);
        var rows = rankings(items, now, busy);
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Opportunity comparison").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addText(content, rankingSummary(rows), 19, INK, true);
        addText(content, "Uses your saved details and up to seven days of calendar availability.", 15, MUTED, false);
        if (busy == null) addCalendarAccess(content, dialog, () -> showComparison(items));
        if (items.stream().anyMatch(item -> RadarJob.isHttps(item.optString("link")))) addButton(content, "Research official rules and dates", false, () -> {
            var prompt = new StringBuilder("Research and compare these opportunities using official organizer pages. "
                + "Verify eligibility, registration cutoff and time zone, and state any uncertainty.\n");
            for (JSONObject item : items) {
                String url = item.optString("link");
                if (RadarJob.isHttps(url) && url.length() <= 300) prompt.append(url).append('\n');
            }
            dialog.dismiss();
            showAssistant(prompt.toString(), false);
        });
        for (var row : rows) {
            var item = items.stream().filter(entry -> entry.optString("id").equals(row.candidate().id())).findFirst().orElse(null);
            if (item == null) continue;
            var card = card(content, Color.WHITE);
            addText(card, row.candidate().title(), 22, INK, true);
            String eligibility = switch (row.candidate().eligibility()) {
                case ELIGIBLE -> "Marked eligible";
                case INELIGIBLE -> "Marked ineligible";
                case UNKNOWN -> "Eligibility needs checking";
            };
            addText(card, eligibility + " · " + row.minutes() + " min prep", 16, INK, false);
            addText(card, row.candidate().datePassed() ? "The saved prep cutoff has passed." : deadlineLabel(item), 15, MUTED, false);
            String fit = switch (row.fit()) {
                case FITS -> "Prep fits the checked calendar window.";
                case TOO_TIGHT -> "The full prep plan doesn’t fit in the checked window.";
                case CONFLICT -> "The event overlaps a calendar event or a time you avoid.";
                case UNCHECKED -> "Calendar fit hasn’t been checked.";
                case UNKNOWN_CUTOFF -> "Set a cutoff to check prep time.";
            };
            addText(card, fit, 15, MUTED, false);
            if (row.candidate().eventUnconfirmed()) addText(card, "Event time or full event availability hasn’t been checked.", 14, MUTED, false);
            if (!row.candidate().sourceChecked()) addText(card, "Verify the organizer’s rules and dates.", 14, MUTED, false);
            if (!row.candidate().matches().isEmpty()) addText(card, "Matches · " + String.join(", ", row.candidate().matches()), 15, ACCENT, true);
            addButton(card, "Open prep", false, () -> { dialog.dismiss(); opportunityDetails(item); });
        }
        dialog.show();
    }

    private void chooseDeadlineRescue() {
        var items = activeOpportunities();
        if (items.isEmpty()) {
            new AlertDialog.Builder(this).setTitle("Deadline rescue").setMessage("Save an active opportunity first.")
                .setNegativeButton("Close", null).show();
            return;
        }
        if (items.size() == 1) {
            showDeadlineRescue(items.get(0));
            return;
        }
        items.sort(Comparator.comparingInt(this::missedPrep).reversed());
        String[] names = items.stream().map(item -> item.optString("title")).toArray(String[]::new);
        new AlertDialog.Builder(this).setTitle("Which plan needs help?")
            .setItems(names, (dialog, which) -> showDeadlineRescue(items.get(which)))
            .setNegativeButton("Cancel", null).show();
    }

    private int missedPrep(JSONObject item) {
        int missed = 0;
        JSONArray saved = item.optJSONArray("prepPlan");
        long now = System.currentTimeMillis();
        int done = completed(item);
        JSONObject running = activeSession();
        for (int i = 0; saved != null && i < saved.length(); i++) {
            JSONObject row = saved.optJSONObject(i);
            if (row == null || row.optInt("index", -1) < done || row.optLong("end") > now) continue;
            if (row.optLong("start") <= 0 || row.optLong("end") <= row.optLong("start")) continue;
            if (item.optString("id").equals(running.optString("itemId")) &&
                running.optString("step").equals(row.optString("label")) && running.optLong("startedAt") < row.optLong("end")) continue;
            boolean logged = sessions.stream().anyMatch(session ->
                item.optString("id").equals(session.optString("itemId")) &&
                row.optString("label").equals(session.optString("step")) &&
                session.optLong("startedAt") < row.optLong("end") && session.optLong("endedAt") > row.optLong("start"));
            if (!logged) missed++;
        }
        return missed;
    }

    private String rescueSummary(OpportunityAdvice.Candidate item, OpportunityAdvice.Rescue plan) {
        return switch (plan.kind()) {
            case COMPLETE -> "Your preparation checklist is complete.";
            case CHECK -> "Check the cutoff and your calendar before deciding. I can’t confirm a workable plan in the next seven days.";
            case PASS -> item.datePassed() ? "The saved prep cutoff has passed. Consider passing."
                : item.eligibility() == OpportunityAdvice.Eligibility.INELIGIBLE ? "You marked this ineligible. Consider passing."
                : "There’s a conflict or too little prep time before the cutoff. Consider passing or checking the organizer’s options.";
            case FULL -> "Your full prep plan fits before the cutoff.";
            case RESCHEDULE -> "You can still fit the full prep plan. Here’s when to move the remaining steps.";
            case SHORTEN -> "A shorter plan fits. Focus on a first pass for each step and keep the eligibility check and submission.";
        };
    }

    private void showDeadlineRescue(JSONObject item) {
        var now = ZonedDateTime.now();
        var calendar = readCalendar(now);
        var candidate = adviceCandidate(item, now);
        int missed = missedPrep(item);
        var plan = OpportunityAdvice.rescue(candidate, now, calendar, planningHours(), missed > 0);
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Deadline rescue").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addText(content, item.optString("title"), 22, INK, true);
        addText(content, rescueSummary(candidate, plan), 16, INK, false);
        if (missed > 0) addText(content, missed + " planned prep blocks have no progress logged.", 15, ACCENT, true);
        if (candidate.dateUnconfirmed() || !candidate.sourceChecked()) {
            addText(content, "Verify the cutoff against the organizer’s page before using the plan.", 15, MUTED, false);
        }
        if (plan.kind() == OpportunityAdvice.RescueKind.CHECK) {
            addCalendarAccess(content, dialog, () -> showDeadlineRescue(item));
            addButton(content, "Edit saved details", false, () -> { dialog.dismiss(); opportunityForm(item, "", ""); });
        }
        if (!plan.slots().isEmpty()) {
            addButton(content, "Track this prep plan", true, () -> {
                var saved = new JSONArray();
                for (var slot : plan.slots()) {
                    var row = new JSONObject();
                    put(row, "index", slot.task().index());
                    put(row, "label", slot.task().step().label());
                    put(row, "start", slot.start().toInstant().toEpochMilli());
                    put(row, "end", slot.end().toEpochMilli());
                    saved.put(row);
                }
                put(item, "prepPlan", saved);
                DeskData.touch(item);
                save("opportunities", opportunities);
                render();
                Toast.makeText(this, "Prep plan saved on your phone.", Toast.LENGTH_SHORT).show();
                dialog.dismiss();
                showTrackedPlan(item);
            });
            for (var slot : plan.slots()) {
                var block = card(content, Color.WHITE);
                addText(block, slot.task().step().label(), 17, INK, true);
                addText(block, formatSlot(slot.start()) + " · " + slot.task().step().minutes() + " min", 15, MUTED, false);
                addButton(block, "Review in calendar", false, () -> insertBlock(item.optString("title"), slot.task().step(), slot.start()));
            }
        }
        if (item.optJSONArray("prepPlan") != null) addButton(content, "View tracked plan", false, () -> {
            dialog.dismiss();
            showTrackedPlan(item);
        });
        if (plan.kind() == OpportunityAdvice.RescueKind.PASS) addButton(content, "Mark as passed", false, () ->
            new AlertDialog.Builder(this).setTitle("Pass on this opportunity?")
                .setMessage("It will stay in Saved with status Passed.")
                .setPositiveButton("Mark passed", (confirm, which) -> {
                    put(item, "state", "Passed");
                    DeskData.touch(item);
                    save("opportunities", opportunities);
                    dialog.dismiss();
                    render();
                }).setNegativeButton("Keep considering", null).show());
        dialog.show();
    }

    private void showTrackedPlan(JSONObject item) {
        var content = dialogBody();
        JSONArray saved = item.optJSONArray("prepPlan");
        for (int i = 0; saved != null && i < saved.length(); i++) {
            JSONObject row = saved.optJSONObject(i);
            if (row == null) continue;
            var start = Instant.ofEpochMilli(row.optLong("start")).atZone(ZoneId.systemDefault());
            long minutes = Math.max(0L, (row.optLong("end") - row.optLong("start")) / 60000);
            String mark = row.optInt("index") < completed(item) ? "Done · " : "";
            addText(content, mark + row.optString("label") + "\n" + formatSlot(start) + " · " + minutes + " min", 16, INK, false);
        }
        addText(content, "Tracking here keeps the plan on your phone. Use Review in calendar to save an event separately.", 15, MUTED, false);
        new AlertDialog.Builder(this).setTitle("Tracked prep plan").setView(scroll(content))
            .setNegativeButton("Close", null).show();
    }

    private void opportunityForm(JSONObject existing, String title, String link) {
        opportunityForm(existing, title, link, null, null, false);
    }

    private void opportunityDraft(AssistantCommand.Capture capture, String link, Instant reportedCutoff) {
        var host = Uri.parse(link).getHost();
        String title = capture.detail().isEmpty() ? (host == null ? "" : host) : capture.detail();
        opportunityForm(null, title, link, capture.type(), reportedCutoff, true);
    }

    private void opportunityForm(JSONObject existing, String title, String link, String draftType,
                                 Instant reportedCutoff, boolean inbox) {
        JSONObject entry = existing == null ? new JSONObject() : existing;
        LinearLayout form = dialogBody();
        EditText name = field(form, "Name", existing == null ? title : entry.optString("title"));
        EditText source = field(form, "Link", existing == null ? link : entry.optString("link"));
        source.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_URI);
        Spinner kind = select(form, "Type", TYPES, index(TYPES, entry.optString("type", draftType == null ? TYPES[0] : draftType)));
        Spinner state = select(form, "Status", STATES, index(STATES, entry.optString("state")));
        var dates = new java.util.EnumMap<Deadlines.Kind, Deadlines.Date>(Deadlines.Kind.class);
        if (inbox) {
            addText(form, "First step · Check the organizer’s rules, eligibility, and date.", 15, ACCENT, true);
            if (reportedCutoff != null) {
                addText(form, "Research reported a cutoff around " + formatSlot(reportedCutoff.atZone(ZoneId.systemDefault()))
                    + ". Check what it applies to before saving.", 15, MUTED, false);
            }
        }
        var dateButtons = new java.util.EnumMap<Deadlines.Kind, Button>(Deadlines.Kind.class);
        for (var label : Deadlines.Kind.values()) {
            dates.put(label, Deadlines.get(entry, label));
            Button date = button(dateLabel(label, dates.get(label)), false, () -> {});
            date.setOnClickListener(view -> editDate(label, dates.get(label), updated -> {
                dates.put(label, updated);
                date.setText(dateLabel(label, updated));
            }));
            form.addView(date);
            dateButtons.put(label, date);
        }
        if (reportedCutoff != null) addButton(form, "Use reported cutoff…", false, () -> {
            var time = reportedCutoff.atZone(ZoneId.systemDefault());
            var kinds = Deadlines.Kind.values();
            String[] labels = java.util.Arrays.stream(kinds).map(item -> item.label).toArray(String[]::new);
            new AlertDialog.Builder(this).setTitle("Which date did the organizer report?")
                .setItems(labels, (d, which) -> {
                    var field = kinds[which];
                    var draft = new Deadlines.Date(field, time.toLocalDate(), time.toLocalTime().withSecond(0).withNano(0), time.getZone());
                    dates.put(field, draft);
                    dateButtons.get(field).setText(dateLabel(field, draft));
                }).setNegativeButton("Cancel", null).show();
        });
        Spinner eligibility = select(form, "Eligibility", ELIGIBILITY, index(ELIGIBILITY, entry.optString("eligibility")));
        EditText topics = field(form, "Opportunity topics, e.g. pitching, design", entry.optString("topics"));
        EditText estimate = minuteField(form, "Remaining prep estimate in minutes (optional)", entry.optInt("prepEstimate"));
        EditText duration = minuteField(form, "Event duration in minutes (optional)", entry.optInt("eventMinutes"));
        var sourceChecked = new android.widget.CheckBox(this);
        sourceChecked.setText(R.string.checked_official_source);
        sourceChecked.setChecked(entry.optBoolean("sourceChecked"));
        form.addView(sourceChecked);
        EditText notes = field(form, "Notes", entry.optString("notes"));
        AlertDialog dialog = formDialog(existing == null ? "Save an opportunity" : "Edit opportunity", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (!required(name)) return;
            String url = value(source);
            if (!url.isEmpty() && (!URL.matcher(url).matches() || Uri.parse(url).getHost() == null)) {
                source.setError("Enter an http or https link");
                return;
            }
            int prep = minutesValue(estimate, 1440);
            int eventMinutes = minutesValue(duration, 10080);
            if (prep < 0 || eventMinutes < 0) return;
            if (sourceChecked.isChecked() && url.isEmpty()) {
                source.setError("Add the organizer’s source link first.");
                return;
            }
            String type = kind.getSelectedItem().toString();
            int previousPrep = entry.optInt("prepEstimate");
            boolean changedType = !type.equals(entry.optString("type"));
            boolean changedPlan = changedType || prep != previousPrep
                || eventMinutes != entry.optInt("eventMinutes");
            boolean changedSource = !url.equals(entry.optString("link"));
            for (var label : Deadlines.Kind.values()) {
                if (!java.util.Objects.equals(Deadlines.get(entry, label), dates.get(label))) {
                    changedPlan = true;
                    changedSource = true;
                }
            }
            if (changedPlan) entry.remove("prepPlan");
            if (changedType) {
                put(entry, "completed", 0);
                entry.remove("stepCompletedAt");
            }
            put(entry, "title", value(name));
            put(entry, "link", url);
            put(entry, "type", type);
            put(entry, "state", state.getSelectedItem().toString());
            put(entry, "topics", value(topics));
            put(entry, "eligibility", eligibility.getSelectedItem().toString());
            put(entry, "prepEstimate", prep);
            put(entry, "prepEstimateAt", prep != 0 && (existing == null || changedType || prep != previousPrep
                || !entry.has("prepEstimateAt")) ? completed(entry) : entry.optInt("prepEstimateAt"));
            put(entry, "eventMinutes", eventMinutes);
            put(entry, "sourceChecked", sourceChecked.isChecked() && (!changedSource || !entry.optBoolean("sourceChecked")));
            for (var label : Deadlines.Kind.values()) Deadlines.set(entry, label, dates.get(label));
            put(entry, "notes", value(notes));
            DeskData.touch(entry);
            if (existing == null) opportunities.add(0, entry);
            if (inbox) clearCapture();
            save("opportunities", opportunities);
            dialog.dismiss();
            tab = 1;
            render();
        });
    }

    private void opportunityDetails(JSONObject entry) {
        LinearLayout content = dialogBody();
        for (var date : Deadlines.all(entry)) addText(content, date.label(), 15, MUTED, false);
        if (!entry.optString("notes").isEmpty()) addText(content, entry.optString("notes"), 16, INK, false);
        List<Planner.Step> steps = Planner.steps(entry.optString("type"));
        int done = completed(entry);
        for (int i = 0; i < steps.size(); i++) {
            Planner.Step step = steps.get(i);
            addText(content, (i < done ? "✓  " : "○  ") + step.label() + " · " + step.minutes() + " min", 16, INK, false);
        }
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(entry.optString("title"))
            .setView(scroll(content)).setNegativeButton("Close", null).create();
        addButton(content, "Save where I left off", false, () -> {
            dialog.dismiss();
            editResume(entry, "", "opportunities");
        });
        if (done < steps.size()) {
            var next = nextStep(entry);
            var suggested = Planner.fit(next, freeMinutes, energyToday());
            addButton(content, "Find prep time", false, () -> planBlock(entry.optString("title"), cutoff(entry), suggested));
            addButton(content, "Deadline rescue", false, () -> { dialog.dismiss(); showDeadlineRescue(entry); });
            addButton(content, "Start " + suggested.minutes() + "-minute prep", false, () -> {
                dialog.dismiss();
                startSession(entry, next, suggested, false);
            });
            addButton(content, "Complete next step", true, () -> {
                setPrepProgress(entry, done + 1);
                save("opportunities", opportunities);
                dialog.dismiss();
                render();
                opportunityDetails(entry);
            });
        }
        if (done > 0) addButton(content, "Undo last step", false, () -> {
            setPrepProgress(entry, done - 1);
            save("opportunities", opportunities);
            dialog.dismiss();
            render();
            opportunityDetails(entry);
        });
        if (!entry.optString("link").isEmpty()) addButton(content, "Open source link", false,
            () -> launch(new Intent(Intent.ACTION_VIEW, Uri.parse(entry.optString("link")))));
        if (!entry.optString("link").isEmpty()) addButton(content, "Research this opportunity", false, () -> {
            dialog.dismiss();
            showAssistant("Research " + entry.optString("title") + " at " + entry.optString("link")
                + ". Verify eligibility and the cutoff, and estimate prep time.", false);
        });
        if (RadarJob.isHttps(entry.optString("link"))) addButton(content, "Watch this page", false, () -> {
            dialog.dismiss();
            radarForm(entry.optString("link"), true);
        });
        addButton(content, "Edit opportunity", false, () -> { dialog.dismiss(); opportunityForm(entry, "", ""); });
        addButton(content, "Delete opportunity", false, () -> confirmDelete("opportunity", () -> {
            opportunities.remove(entry);
            save("opportunities", opportunities);
            dialog.dismiss();
            render();
        }));
        dialog.show();
    }

    private void showGoals() {
        heading("Goals", "Connect what you want long term with something you can do this week.");
        addButton(page, "Set a goal", true, () -> goalForm(null));
        addButton(page, "Phone / laptop handoff", false, this::showHandoff);
        if (goals.isEmpty()) {
            LinearLayout example = card(page, TINT);
            addText(example, "Build a portfolio by June", 22, INK, true);
            addText(example, "This month · Draft one case study\nThis week · Outline a project for 25 minutes", 16, MUTED, false);
        }
        for (JSONObject goal : goals) {
            LinearLayout card = card(page, Color.WHITE);
            addText(card, goal.optString("title"), 22, INK, true);
            addText(card, "Long term", 13, ACCENT, true);
            addText(card, goal.optString("long"), 16, INK, false);
            addText(card, "This month", 13, ACCENT, true);
            addText(card, goal.optString("month"), 16, INK, false);
            addText(card, goal.optBoolean("done") ? "This week · Done" : "This week", 13, ACCENT, true);
            addText(card, goal.optString("week"), 16, INK, false);
            addButton(card, goal.optBoolean("done") ? "Reopen weekly action" : "Complete weekly action", true, () -> {
                put(goal, "done", !goal.optBoolean("done"));
                put(goal, "completedAt", goal.optBoolean("done") ? System.currentTimeMillis() : 0L);
                DeskData.touch(goal);
                save("goals", goals);
                render();
            });
            addButton(card, "Edit plan", false, () -> goalForm(goal));
            addButton(card, "Save where I left off", false, () -> editResume(goal, "", "goals"));
        }
    }

    private record ResumeProject(JSONObject row, String collection) {}

    private ResumeProject findProject(String name) {
        var candidates = new ArrayList<ResumeProject>();
        for (var row : opportunities) if (active(row)) candidates.add(new ResumeProject(row, "opportunities"));
        for (var row : goals) candidates.add(new ResumeProject(row, "goals"));
        var exact = candidates.stream().filter(item -> item.row().optString("title").equalsIgnoreCase(name))
            .collect(java.util.stream.Collectors.toList());
        if (exact.size() == 1) return exact.get(0);
        if (!exact.isEmpty()) return null;
        String query = name.toLowerCase(java.util.Locale.ROOT);
        var partial = candidates.stream().filter(item -> item.row().optString("title").toLowerCase(java.util.Locale.ROOT).contains(query))
            .collect(java.util.stream.Collectors.toList());
        return partial.size() == 1 ? partial.get(0) : null;
    }

    private static boolean validProjectLink(String link) {
        var uri = Uri.parse(link);
        return ("https".equalsIgnoreCase(uri.getScheme()) || "http".equalsIgnoreCase(uri.getScheme()))
            && uri.getHost() != null && uri.getUserInfo() == null;
    }

    private void editResume(JSONObject row, String detail, String collection) {
        var form = dialogBody();
        addText(form, row.optString("title"), 16, INK, true);
        var match = URL.matcher(detail);
        String captured = match.find() ? match.group().replaceFirst("[).,;!?]+$", "") : "";
        var step = field(form, "Next step", detail.isEmpty() ? row.optString("resumeStep") : detail.replace(captured, "").trim());
        var link = field(form, "Project link (optional)", captured.isEmpty() ? row.optString("resumeLink") : captured);
        var dialog = formDialog("Save where I left off", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (!required(step)) return;
            String url = value(link);
            if (!url.isEmpty() && !validProjectLink(url)) {
                link.setError("Enter a web link.");
                return;
            }
            put(row, "resumeStep", value(step));
            put(row, "resumeLink", url);
            DeskData.touch(row);
            save(collection, collection.equals("goals") ? goals : opportunities);
            dialog.dismiss();
            render();
        });
    }

    private AssistantReply resumeReply(ResumeProject project, boolean editing, String detail) {
        if (project == null) return new AssistantReply("Use the exact title of a saved goal or active opportunity.", null, null);
        var row = project.row();
        String title = row.optString("title");
        if (editing) return new AssistantReply("Review the next step for " + title + ".", "Review next step",
            () -> editResume(row, detail, project.collection()));
        boolean goal = project.collection().equals("goals");
        String step = row.optString("resumeStep");
        if (step.isEmpty()) {
            step = goal ? row.optString("week") : completed(row) < Planner.steps(row.optString("type")).size()
                ? nextStep(row).label() : "Your prep checklist is complete.";
        }
        String link = row.optString("resumeLink", row.optString("link"));
        if (validProjectLink(link)) return new AssistantReply(title + ". " + step, "Open project link",
            () -> launch(new Intent(Intent.ACTION_VIEW, Uri.parse(link))));
        return new AssistantReply(title + ". " + step, goal ? "Open goal" : "Open prep checklist",
            () -> { if (goal) goalForm(row); else opportunityDetails(row); });
    }

    private void goalForm(JSONObject existing) {
        goalForm(existing, "");
    }

    private void goalForm(JSONObject existing, String draft) {
        JSONObject goal = existing == null ? new JSONObject() : existing;
        LinearLayout form = dialogBody();
        EditText title = field(form, "Goal name", goal.optString("title", draft));
        EditText longTerm = field(form, "Long term · what would success look like?", goal.optString("long"));
        EditText month = field(form, "This month · one measurable milestone", goal.optString("month"));
        EditText week = field(form, "This week · one concrete action", goal.optString("week"));
        AlertDialog dialog = formDialog("Goal plan", form);
        if (existing == null) addButton(form, "Try a starter plan", false, () -> {
            String[] templates = {"Enter a hackathon", "Build a portfolio", "Learn a skill"};
            new AlertDialog.Builder(this).setTitle("Choose a starting point").setItems(templates, (picker, which) -> {
                if (value(title).isEmpty()) title.setText(templates[which]);
                if (value(longTerm).isEmpty()) longTerm.setText(new String[]{
                    "Submit a working demo and give a short pitch",
                    "Publish a portfolio with three case studies",
                    "Use the skill independently on a real project"
                }[which]);
                if (value(month).isEmpty()) month.setText(new String[]{
                    "Choose an event and finish a small practice demo",
                    "Draft and review the first case study",
                    "Finish a short course and build one practice project"
                }[which]);
                if (value(week).isEmpty()) week.setText(new String[]{
                    "Shortlist two events and check the rules and dates",
                    "Select one project and outline its problem, approach, and outcome",
                    "Choose one resource and complete the first hands-on exercise"
                }[which]);
            }).show();
        });
        if (existing != null) addButton(form, "Delete goal", false, () -> confirmDelete("goal", () -> {
            goals.remove(goal);
            save("goals", goals);
            dialog.dismiss();
            render();
        }));
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (!required(title) || !required(longTerm) || !required(month) || !required(week)) return;
            if (!value(week).equals(goal.optString("week")) || !value(month).equals(goal.optString("month"))) {
                put(goal, "done", false);
            }
            put(goal, "title", value(title));
            put(goal, "long", value(longTerm));
            put(goal, "month", value(month));
            put(goal, "week", value(week));
            DeskData.touch(goal);
            if (existing == null) goals.add(0, goal);
            save("goals", goals);
            dialog.dismiss();
            tab = 2;
            render();
        });
    }

    private void showCheckIn() {
        heading("Check-in", "Plan around the energy you have today.");
        JSONObject existing = todayCheckIn();
        addButton(page, existing == null ? "Log today's check-in" : "Edit today's check-in", true, () -> checkInForm(existing));
        int recent = 0;
        int mood = 0;
        int energy = 0;
        for (JSONObject entry : checkIns) {
            if (LocalDate.parse(entry.optString("date")).isBefore(LocalDate.now().minusDays(6))) continue;
            recent++;
            mood += entry.optInt("mood");
            energy += entry.optInt("energy");
        }
        if (recent > 0) {
            LinearLayout summary = card(page, TINT);
            addText(summary, "Last 7 days", 22, INK, true);
            addText(summary, String.format(java.util.Locale.getDefault(), "%d check-ins · Mood %.1f/5 · Energy %.1f/5",
                recent, (double) mood / recent, (double) energy / recent), 15, INK, false);
        }
        for (JSONObject entry : checkIns) {
            LinearLayout card = card(page, Color.WHITE);
            addText(card, formatDate(LocalDate.parse(entry.optString("date"))), 17, INK, true);
            addText(card, "Mood " + entry.optInt("mood") + "/5 · Energy " + entry.optInt("energy") + "/5", 15, MUTED, false);
            if (!entry.optString("note").isEmpty()) addText(card, entry.optString("note"), 16, INK, false);
            addButton(card, "Edit entry", false, () -> checkInForm(entry));
        }
    }

    private JSONObject todayCheckIn() {
        String today = LocalDate.now().toString();
        return checkIns.stream().filter(entry -> today.equals(entry.optString("date"))).findFirst().orElse(null);
    }

    private void checkInForm(JSONObject existing) {
        checkInForm(existing, 0, 0);
    }

    private void checkInForm(JSONObject existing, int suggestedMood, int suggestedEnergy) {
        JSONObject entry = existing == null ? new JSONObject() : existing;
        LinearLayout form = dialogBody();
        String[] levels = {"1 · Very low", "2 · Low", "3 · Medium", "4 · Good", "5 · High"};
        Spinner mood = select(form, "Mood", levels, (suggestedMood > 0 ? suggestedMood : entry.optInt("mood", 3)) - 1);
        Spinner energy = select(form, "Energy", levels, (suggestedEnergy > 0 ? suggestedEnergy : entry.optInt("energy", 3)) - 1);
        EditText note = field(form, "Optional note", entry.optString("note"));
        AlertDialog dialog = formDialog("Mood and energy", form);
        if (existing != null) addButton(form, "Delete entry", false, () -> confirmDelete("check-in", () -> {
            checkIns.remove(entry);
            save("checkIns", checkIns);
            dialog.dismiss();
            render();
        }));
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (existing == null) {
                put(entry, "date", LocalDate.now().toString());
                checkIns.add(0, entry);
            }
            put(entry, "mood", mood.getSelectedItemPosition() + 1);
            put(entry, "energy", energy.getSelectedItemPosition() + 1);
            put(entry, "note", value(note));
            put(entry, "updatedAt", Math.max(System.currentTimeMillis(), entry.optLong("updatedAt") + 1));
            save("checkIns", checkIns);
            dialog.dismiss();
            render();
        });
    }

    private void planBlock(String title, Instant cutoff, Planner.Step step) {
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
            new AlertDialog.Builder(this).setTitle("Find time in your calendar")
                .setMessage("Allow calendar access to check for conflicts, or open your calendar to pick a time yourself.")
                .setPositiveButton("Allow access", (dialog, which) -> {
                    afterCalendarPermission = () -> planBlock(title, cutoff, step);
                    requestPermissions(new String[]{Manifest.permission.READ_CALENDAR}, 1);
                })
                .setNeutralButton("Pick a time myself", (dialog, which) -> insertBlock(title, step, null))
                .setNegativeButton("Cancel", null).show();
            return;
        }
        ZonedDateTime now = ZonedDateTime.now();
        List<Planner.Busy> busy = readCalendar(now);
        if (busy == null) {
            new AlertDialog.Builder(this).setMessage("Calendar availability is unavailable. Choose a time in your calendar.")
                .setPositiveButton("Open calendar", (dialog, which) -> insertBlock(title, step, null))
                .setNegativeButton("Cancel", null).show();
            return;
        }
        ZonedDateTime start = Planner.firstSlotBefore(now, cutoff, step.minutes(), busy, planningHours());
        String message = start == null ? "No free block found in the next seven days before the cutoff."
            : formatSlot(start) + " · " + step.minutes() + " min\n" + step.label();
        new AlertDialog.Builder(this).setTitle(start == null ? "Find another time" : "Suggested prep block").setMessage(message)
            .setPositiveButton("Open calendar", (dialog, which) -> insertBlock(title, step, start))
            .setNegativeButton("Cancel", null).show();
    }

    private List<Planner.Busy> calendarBusy(ZonedDateTime now) {
        var slots = CalendarFocus.calendarSlots(this, now);
        return slots == null ? null : slots.stream().map(CalendarFocus.CalendarSlot::time).collect(java.util.stream.Collectors.toList());
    }

    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] result) {
        super.onRequestPermissionsResult(requestCode, permissions, result);
        if (requestCode == 3) {
            var callback = microphonePermission;
            microphonePermission = null;
            if (callback != null) callback.accept(result.length > 0 && result[0] == PackageManager.PERMISSION_GRANTED);
            return;
        }
        if (requestCode == 2) {
            if (result.length > 0 && result[0] == PackageManager.PERMISSION_GRANTED) setReminders(true);
            return;
        }
        if (requestCode == 4) {
            if (result.length > 0 && result[0] == PackageManager.PERMISSION_GRANTED) setCalendarAlerts(true);
            return;
        }
        if (requestCode != 1) return;
        Runnable pending = afterCalendarPermission;
        afterCalendarPermission = null;
        if (result.length > 0 && result[0] == PackageManager.PERMISSION_GRANTED) {
            watchCalendar();
            if (pending != null) pending.run();
        }
    }

    private void insertBlock(String title, Planner.Step step, ZonedDateTime start) {
        Intent intent = new Intent(Intent.ACTION_INSERT, CalendarContract.Events.CONTENT_URI)
            .putExtra(CalendarContract.Events.TITLE, title + " · " + step.label());
        if (start != null) intent.putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, start.toInstant().toEpochMilli())
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, start.plusMinutes(step.minutes()).toInstant().toEpochMilli());
        launch(intent);
    }

    private void launch(Intent intent) {
        try {
            startActivity(intent);
        } catch (android.content.ActivityNotFoundException error) {
            Toast.makeText(this, "No app is available to open this.", Toast.LENGTH_LONG).show();
        }
    }

    private void confirmDelete(String type, Runnable remove) {
        new AlertDialog.Builder(this).setTitle("Delete this " + type + "?")
            .setPositiveButton("Delete", (dialog, which) -> remove.run()).setNegativeButton("Cancel", null).show();
    }

    private boolean active(JSONObject item) {
        return item.optString("state").equals("Committed") || item.optString("state").equals("Considering");
    }

    private int completed(JSONObject item) {
        return Math.max(0, Math.min(item.optInt("completed"), Planner.steps(item.optString("type")).size()));
    }

    private Instant cutoff(JSONObject entry) {
        return cutoff(entry, ZonedDateTime.now());
    }

    private Instant cutoff(JSONObject entry, ZonedDateTime now) {
        var next = Deadlines.next(entry, now);
        if (next == null) return Deadlines.all(entry).isEmpty() ? null : now.toInstant();
        return next.time() == null ? next.day().atStartOfDay(next.zone()).toInstant() : next.at().toInstant();
    }

    private String formatDate(LocalDate date) {
        return date.format(DateTimeFormatter.ofPattern("EEE, d MMM uuuu"));
    }

    private String deadlineLabel(JSONObject entry) {
        var next = Deadlines.next(entry, ZonedDateTime.now());
        if (next != null) return next.label();
        return Deadlines.all(entry).isEmpty() ? "Set a deadline" : "All dates have passed";
    }

    private String formatSlot(ZonedDateTime date) {
        return date.format(DateTimeFormatter.ofPattern("EEE, d MMM · h:mm a"));
    }

    private String dateLabel(Deadlines.Kind kind, Deadlines.Date date) {
        return date == null ? "Set " + kind.label.toLowerCase(java.util.Locale.ROOT) + " date" : date.label();
    }

    private void editDate(Deadlines.Kind kind, Deadlines.Date existing, java.util.function.Consumer<Deadlines.Date> onSave) {
        LinearLayout form = dialogBody();
        LocalDate[] day = {existing == null ? LocalDate.now() : existing.day()};
        LocalTime[] time = {existing == null ? null : existing.time()};
        Button date = button(formatDate(day[0]), false, () -> {});
        date.setOnClickListener(view -> new DatePickerDialog(this, (picker, year, month, pickedDay) -> {
            day[0] = LocalDate.of(year, month + 1, pickedDay);
            date.setText(formatDate(day[0]));
        }, day[0].getYear(), day[0].getMonthValue() - 1, day[0].getDayOfMonth()).show());
        form.addView(date);
        Button clock = button(time[0] == null ? "Set time (optional)" : time[0].toString(), false, () -> {});
        clock.setOnClickListener(view -> new android.app.TimePickerDialog(this, (picker, hour, minute) -> {
            time[0] = LocalTime.of(hour, minute);
            clock.setText(time[0].toString());
        }, time[0] == null ? 17 : time[0].getHour(), time[0] == null ? 0 : time[0].getMinute(),
            android.text.format.DateFormat.is24HourFormat(this)).show());
        form.addView(clock);
        addButton(form, "Use date only", false, () -> {
            time[0] = null;
            clock.setText(R.string.set_optional_time);
        });
        EditText zone = field(form, "Time zone (e.g. Asia/Kolkata)", (existing == null ? ZoneId.systemDefault() : existing.zone()).getId());
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(kind.label).setView(scroll(form))
            .setPositiveButton("Save date", null).setNegativeButton("Cancel", null)
            .setNeutralButton("Clear date", (d, which) -> onSave.accept(null)).show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            try {
                onSave.accept(new Deadlines.Date(kind, day[0], time[0], ZoneId.of(value(zone))));
                dialog.dismiss();
            } catch (java.time.DateTimeException error) {
                zone.setError("Use a region time zone, e.g. Asia/Kolkata");
            }
        });
    }

    private void setReminders(boolean enabled) {
        if (enabled && android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 2);
            return;
        }
        getPreferences(MODE_PRIVATE).edit().putBoolean("reminders", enabled).apply();
        ReminderReceiver.update(this, false);
        render();
    }

    private List<Planner.Request> dailyRequests(ZonedDateTime now) {
        int energy = energyToday();
        return weeklyRequests(now, selectedWeeklyGoal()).stream().map(request -> new Planner.Request(
            request.id(), request.title(), Planner.fit(request.step(), request.step().minutes(), energy),
            request.cutoff())).collect(java.util.stream.Collectors.toList());
    }

    private Workload.Item workloadItem(JSONObject row, Planner.Step step, Instant deadline, boolean goal, boolean work, ZonedDateTime now) {
        String id = row.optString("id");
        boolean tracked = focus.stream().anyMatch(block -> block.optLong("doneAt") == 0
            && block.optLong("end") > now.toInstant().toEpochMilli() && id.equals(block.optString("itemId"))
            && (step.label().equals(block.optString("step"))
                || ("Start with a rough pass: " + step.label()).equals(block.optString("step"))));
        return new Workload.Item(new Planner.Request(id, row.optString("title"), step, deadline), goal, work, tracked);
    }

    private List<String> workTasks() {
        return WorkList.lines(getPreferences(MODE_PRIVATE).getString("workList", ""));
    }

    private List<String> allWorkTasks() {
        var tasks = new java.util.LinkedHashSet<>(workTasks());
        tasks.addAll(WorkList.lines(getPreferences(MODE_PRIVATE).getString("macWorkList", "")));
        return new ArrayList<>(tasks);
    }

    private JSONObject workTask(String title) {
        var row = new JSONObject();
        put(row, "id", WorkList.itemId(title));
        put(row, "title", title);
        put(row, "type", "Work list");
        return row;
    }

    private void showWorkload() {
        var now = ZonedDateTime.now();
        var items = new ArrayList<Workload.Item>();
        var sources = new java.util.HashMap<String, JSONObject>();
        var considering = new ArrayList<JSONObject>();
        for (var item : activeOpportunities()) {
            if (item.optString("state").equals("Considering")) {
                considering.add(item);
            } else if (completed(item) < Planner.steps(item.optString("type")).size()) {
                items.add(workloadItem(item, nextStep(item), cutoff(item, now), false, false, now));
                sources.put(item.optString("id"), item);
            }
        }
        for (var goal : goals) {
            if (goal.optBoolean("done") || goal.optString("week").trim().isEmpty()) continue;
            items.add(workloadItem(goal, goalStep(goal), null, true, false, now));
            sources.put(goal.optString("id"), goal);
        }
        for (String title : allWorkTasks()) {
            var item = workTask(title);
            items.add(workloadItem(item, new Planner.Step("Work on this task", 25), null, false, true, now));
            sources.put(item.optString("id"), item);
        }
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Workload manager").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        var checkIn = todayCheckIn();
        addButton(content, checkIn == null ? "Mood and energy check-in" : "Energy today · " + energyToday() + "/5",
            false, () -> { dialog.dismiss(); tab = 3; render(); });
        if (items.isEmpty() && considering.isEmpty()) {
            addText(content, "Commit to an opportunity, add a weekly goal, or talk through a plan to get started.", 16, MUTED, false);
        }
        var busy = readCalendar(now);
        if (busy == null && !items.isEmpty()) {
            addText(content, "Calendar availability is unknown. You can still review priorities and start a timer.", 15, MUTED, false);
            if (checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
                addButton(content, "Check my calendar", true, () -> {
                    dialog.dismiss();
                    afterCalendarPermission = this::showWorkload;
                    requestPermissions(new String[]{Manifest.permission.READ_CALENDAR}, 1);
                });
            }
        }
        var entries = Workload.plan(now, items, busy, planningHours());
        var next = entries.stream().filter(entry -> entry.status() == Workload.Status.TODAY || entry.status() == Workload.Status.UNCHECKED)
            .findFirst().orElse(null);
        for (var entry : entries) {
            var item = entry.item();
            var request = item.request();
            var source = sources.get(request.id());
            var row = card(content, entry == next ? TINT : Color.WHITE);
            if (entry == next) addText(row, "Start here", 14, ACCENT, true);
            addText(row, request.title(), 19, INK, true);
            addText(row, request.step().label() + " · " + request.step().minutes() + " min", 16, INK, false);
            if (!item.work() && !item.goal()) addText(row, deadlineLabel(source), 15, MUTED, false);
            addText(row, switch (entry.status()) {
                case TODAY, THIS_WEEK -> "Suggested slot · " + formatSlot(entry.start());
                case NO_SLOT -> "No slot fits in the next 7 days before the cutoff.";
                case ALREADY_TRACKED -> "Already in tracked focus blocks.";
                case UNCHECKED -> "Time pending calendar check.";
            }, 15, MUTED, false);
            if (entry.start() != null) addButton(row, "Review focus block", false, () -> {
                dialog.dismiss();
                showFocusDraft(new FocusDraft(request, entry.start(), ""), this::showWorkload);
            });
            if (entry.status() == Workload.Status.ALREADY_TRACKED) {
                addButton(row, "Open tracked blocks", false, () -> { dialog.dismiss(); showFocusBlocks(); });
            } else if (request.cutoff() == null || request.cutoff().isAfter(now.toInstant())) {
                addButton(row, "Start focus timer", entry == next, () -> {
                    dialog.dismiss();
                    startSession(source, request.step(), Planner.fit(request.step(), freeMinutes, energyToday()), item.goal());
                });
            }
            if (!item.work()) addButton(row, item.goal() ? "Open goal" : "Open checklist", false, () -> {
                dialog.dismiss();
                if (item.goal()) goalForm(source); else opportunityDetails(source);
            });
        }
        if (!considering.isEmpty()) section(content, "Decide whether to commit");
        for (var item : considering) {
            var row = card(content, Color.WHITE);
            addText(row, item.optString("title"), 17, INK, true);
            addText(row, deadlineLabel(item), 15, MUTED, false);
            addButton(row, "Review opportunity", false, () -> { dialog.dismiss(); opportunityDetails(item); });
        }
        dialog.show();
    }

    private void showDailyPlan() {
        ZonedDateTime now = ZonedDateTime.now();
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Today’s plan").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        var busy = readCalendar(now);
        var requests = dailyRequests(now);
        addProgress(content, now.toLocalDate(), now.getZone(), false);
        addText(content, deadlineReply(now).answer(), 16, INK, false);
        if (requests.isEmpty()) {
            addText(content, "Commit to an opportunity or set a weekly goal action to get a plan.", 16, MUTED, false);
            addButton(content, "Open goals", false, () -> { dialog.dismiss(); tab = 2; render(); });
        } else if (busy == null) {
            addText(content, "Calendar availability is unavailable. Here are the priorities you can plan.", 16, MUTED, false);
            if (checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
                addButton(content, "Check my calendar", true, () -> {
                    dialog.dismiss();
                    afterCalendarPermission = this::showDailyPlan;
                    requestPermissions(new String[]{Manifest.permission.READ_CALENDAR}, 1);
                });
            }
        }
        if (busy == null) {
            for (var request : requests) {
                addText(content, request.title() + " · " + request.step().label() + " · " + request.step().minutes()
                    + " min", 16, INK, false);
            }
        } else {
            var blocks = Planner.today(now, requests, busy, planningHours());
            blocks.sort(Comparator.comparing(Planner.Block::start, Comparator.nullsLast(Comparator.naturalOrder())));
            for (var block : blocks) {
                var request = block.request();
                var row = card(content, Color.WHITE);
                addText(row, request.title(), 19, INK, true);
                addText(row, request.step().label() + " · " + request.step().minutes() + " min", 16, INK, false);
                var start = block.start();
                addText(row, start == null ? "No time fits today before the cutoff." : formatSlot(start), 15, MUTED, false);
                if (start != null) addButton(row, "Track or review block", false, () -> {
                    dialog.dismiss();
                    showFocusDraft(new FocusDraft(request, start, ""), this::showDailyPlan);
                });
            }
        }
        addButton(content, "Plan the next 7 days", false, () -> { dialog.dismiss(); showWeek(); });
        dialog.show();
    }

    private void showWeek() {
        ZonedDateTime now = ZonedDateTime.now();
        LinearLayout content = dialogBody();
        boolean calendarAllowed = checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED;
        List<Planner.Busy> busy = readCalendar(now);
        AlertDialog dialog = new AlertDialog.Builder(this)
            .setTitle("Next 7 days").setView(scroll(content)).setNegativeButton("Close", null).create();
        if (busy == null) {
            addText(content, "Connect your calendar to check suggested blocks against existing events.", 16, MUTED, false);
            if (!calendarAllowed) addButton(content, "Check my calendar", true, () -> {
                dialog.dismiss();
                afterCalendarPermission = this::showWeek;
                requestPermissions(new String[]{Manifest.permission.READ_CALENDAR}, 1);
            });
        }
        List<JSONObject> availableGoals = new ArrayList<>();
        for (JSONObject goal : goals) if (!goal.optBoolean("done")) availableGoals.add(goal);
        JSONObject goal = selectedWeeklyGoal();
        if (goal != null) addText(content, "Monthly milestone · " + goal.optString("month"), 15, ACCENT, true);
        List<Planner.Request> requests = weeklyRequests(now, goal);
        if (availableGoals.size() > 1) addButton(content, "Choose a weekly goal", false, () -> {
            String[] names = availableGoals.stream().map(item -> item.optString("title")).toArray(String[]::new);
            new AlertDialog.Builder(this).setTitle("Weekly goal").setItems(names, (picker, index) -> {
                getPreferences(MODE_PRIVATE).edit().putString("weeklyGoal", availableGoals.get(index).optString("id")).apply();
                dialog.dismiss();
                showWeek();
            }).show();
        });
        if (requests.isEmpty()) addText(content, "Commit to an opportunity or set a weekly goal action to get a plan.", 16, MUTED, false);
        for (Planner.Block block : Planner.week(now, requests, busy == null ? java.util.Collections.emptyList() : busy, planningHours())) {
            var request = block.request();
            var step = request.step();
            LinearLayout row = card(content, Color.WHITE);
            addText(row, request.title(), 19, INK, true);
            addText(row, step.label() + " · " + step.minutes() + " min", 15, INK, false);
            var start = block.start();
            addText(row, start == null ? "No block fits before the cutoff" :
                formatSlot(start) + (busy == null ? " · calendar unchecked" : ""), 15, MUTED, false);
            if (start != null && busy != null) addButton(row, "Track or review block", false, () -> {
                dialog.dismiss();
                showFocusDraft(new FocusDraft(request, start, ""), this::showWeek);
            });
            else if (start != null) addButton(row, "Review in calendar", false, () -> {
                dialog.dismiss();
                insertBlock(request.title(), step, start);
            });
        }
        addText(content, "Upcoming dates", 20, INK, true);
        var due = new ArrayList<java.util.Map.Entry<Deadlines.Date, JSONObject>>();
        for (JSONObject item : opportunities) if (active(item)) {
            for (var date : Deadlines.all(item)) if (date.at().isAfter(now) && date.at().isBefore(now.plusDays(7))) {
                due.add(new java.util.AbstractMap.SimpleImmutableEntry<>(date, item));
            }
        }
        due.sort(Comparator.comparing(entry -> entry.getKey().at().toInstant()));
        if (due.isEmpty()) addText(content, "No upcoming dates saved.", 15, MUTED, false);
        for (var entry : due) addText(content, entry.getValue().optString("title") + "\n" + entry.getKey().label(), 15, MUTED, false);
        addButton(content, "Review last 7 days", false, () -> { dialog.dismiss(); showWeeklyReview(now); });
        dialog.show();
    }

    private void showWeeklyReview(ZonedDateTime now) {
        LinearLayout content = dialogBody();
        long since = now.minusDays(7).toInstant().toEpochMilli();
        int completed = 0;
        for (JSONObject goal : goals) if (goal.optLong("completedAt") >= since) {
            completed++;
            addText(content, "Done · " + goal.optString("week"), 16, INK, false);
        }
        if (completed == 0) addText(content, "No weekly goal actions marked done in the last 7 days.", 16, MUTED, false);
        for (JSONObject item : opportunities) {
            var dates = item.optJSONArray("stepCompletedAt");
            var steps = Planner.steps(item.optString("type"));
            for (int i = 0; dates != null && i < Math.min(completed(item), dates.length()); i++) {
                if (dates.optLong(i) >= since) addText(content, item.optString("title") + " · " + steps.get(i).label(), 15, INK, false);
            }
        }
        int count = 0;
        long seconds = 0;
        for (JSONObject session : sessions) if (session.optLong("endedAt") >= since) {
            count++;
            seconds += session.optLong("seconds");
        }
        addText(content, count + " prep sessions · " + Math.round(seconds / 60.0) + " min logged", 16, ACCENT, true);
        for (JSONObject session : sessions) if (session.optLong("endedAt") >= since) {
            addText(content, session.optString("title") + " · " + session.optString("step") + " · "
                + Math.round(session.optLong("seconds") / 60.0) + " min", 15, MUTED, false);
        }
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Weekly review").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addProgress(content, now.toLocalDate(), now.getZone(), true);
        addWeeklyAdvice(content, dialog, now);
        for (JSONObject goal : goals) addButton(content, "Choose next action · " + goal.optString("title"),
            false, () -> { dialog.dismiss(); goalForm(goal); });
        dialog.show();
    }

    private JSONObject targetFor(Progress.Period period) {
        return targets.stream().filter(row -> period.id().equals(row.optString("id"))).findFirst().orElse(null);
    }

    private long loggedSeconds(Progress.Period period) {
        return sessions.stream().filter(row -> period.contains(row.optLong("endedAt")))
            .mapToLong(row -> Math.max(0L, row.optLong("seconds"))).sum();
    }

    private String progressSummary(Progress.Period period) {
        var target = targetFor(period);
        if (target != null) period = targetPeriod(target);
        var measured = period;
        long seconds = loggedSeconds(period);
        long done = sessions.stream().filter(row -> measured.contains(row.optLong("endedAt")) && row.optBoolean("completed")).count();
        long blocks = focus.stream().filter(row -> measured.contains(row.optLong("doneAt"))).count();
        int minutes = target == null ? 0 : target.optInt("minutes");
        return Math.round(seconds / 60.0) + (minutes == 0 ? " min logged · no target set"
            : " / " + minutes + " min · " + Progress.percent(seconds, minutes) + "%")
            + "\n" + done + " steps completed in logged sessions · " + blocks + " focus blocks marked done";
    }

    private Progress.Period targetPeriod(JSONObject row) {
        return Progress.period(LocalDate.parse(row.optString("date")), ZoneId.of(row.optString("zone")), row.optBoolean("weekly"));
    }

    private void addProgress(LinearLayout content, LocalDate date, ZoneId zone, boolean weekly) {
        var period = Progress.period(date, zone, weekly);
        addText(content, weekly ? "Week of " + period.start() : "Today", 18, INK, true);
        JSONObject target = targetFor(period);
        if (target != null && target.optInt("minutes") > 0) {
            int percent = Progress.percent(loggedSeconds(targetPeriod(target)), target.optInt("minutes"));
            var meter = new android.widget.ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
            meter.setMax(100);
            meter.setProgress(Math.min(100, percent));
            meter.setProgressTintList(android.content.res.ColorStateList.valueOf(ACCENT));
            meter.setProgressBackgroundTintList(android.content.res.ColorStateList.valueOf(0xffdbe7ef));
            meter.setContentDescription(percent + "% of focus target completed");
            content.addView(meter, new LinearLayout.LayoutParams(-1, dp(12)));
        }
        addText(content, progressSummary(period), 16, MUTED, false);
    }

    private void showTargets() {
        var now = ZonedDateTime.now();
        var today = now.toLocalDate();
        var zone = now.getZone();
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Targets and progress").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        for (boolean weekly : new boolean[]{false, true}) {
            var period = Progress.period(today, zone, weekly);
            var target = targetFor(period);
            addProgress(content, today, zone, weekly);
            addButton(content, weekly ? "Set this week’s target" : "Set today’s target", false, () -> {
                dialog.dismiss();
                editTarget(period, target == null ? 0 : target.optInt("minutes"), this::showTargets);
            });
        }
        var history = targets.stream().filter(row -> {
            var period = targetPeriod(row);
            return !period.start().equals(Progress.period(today, zone, period.weekly()).start());
        }).sorted(Comparator.comparing((JSONObject row) -> row.optString("date")).reversed())
            .collect(java.util.stream.Collectors.toList());
        if (!history.isEmpty()) addText(content, "Saved targets", 20, INK, true);
        for (var row : history) {
            var period = targetPeriod(row);
            addText(content, (period.weekly() ? "Week of " : "") + period.start() + "\n" + progressSummary(period),
                16, INK, false);
        }
        dialog.show();
    }

    private void editTarget(Progress.Period period, int suggested, Runnable after) {
        var form = dialogBody();
        addText(form, (period.weekly() ? "Week of " : "Daily target for ") + period.start(), 16, INK, false);
        var field = minuteField(form, "Focus minutes", suggested);
        var dialog = formDialog("Focus target", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            int minutes = minutesValue(field, period.weekly() ? 10080 : 1440);
            if (minutes <= 0) {
                if (minutes == 0) field.setError("Enter at least one minute.");
                return;
            }
            var existing = targetFor(period);
            var row = existing == null ? new JSONObject() : existing;
            put(row, "id", period.id());
            put(row, "title", period.weekly() ? "Weekly focus target" : "Daily focus target");
            put(row, "date", period.start().toString());
            put(row, "zone", existing == null ? period.zone().getId() : row.optString("zone"));
            put(row, "weekly", period.weekly());
            put(row, "minutes", minutes);
            DeskData.touch(row);
            if (existing == null) targets.add(row);
            save("targets", targets);
            dialog.dismiss();
            after.run();
        });
    }

    private void addWeeklyAdvice(LinearLayout content, AlertDialog dialog, ZonedDateTime now) {
        var date = now.toLocalDate();
        var zone = now.getZone();
        var last = Progress.period(date.minusWeeks(1), zone, true);
        var earlier = Progress.period(date.minusWeeks(2), zone, true);
        long recent = loggedSeconds(last);
        long previous = loggedSeconds(earlier);
        if (recent + previous > 0) {
            int minutes = (int) Math.max(5, Math.min(10080, Math.round((recent + previous) / 120.0 / 5) * 5));
            addText(content, "Try " + minutes + " focus minutes next week. That’s close to your weekly average over the last two full weeks.",
                16, MUTED, false);
            addButton(content, "Review next week’s target", false, () -> {
                dialog.dismiss();
                editTarget(Progress.period(date.plusWeeks(1), zone, true), minutes, () -> showWeeklyReview(ZonedDateTime.now()));
            });
        }
        long missedEvenings = focus.stream().filter(row -> row.optLong("doneAt") == 0
            && last.contains(row.optLong("start")) && Instant.ofEpochMilli(row.optLong("start")).atZone(zone).getHour() >= 17).count();
        if (missedEvenings >= 2) {
            addText(content, missedEvenings + " evening focus blocks were left open last week. Try booking your top priority before 5 PM.",
                16, MUTED, false);
        }
    }

    private record FocusDraft(Planner.Request request, ZonedDateTime start, String existingId) {}

    private String morningBrief(ZonedDateTime now) {
        var week = Progress.period(now.toLocalDate(), now.getZone(), true);
        String name = getPreferences(MODE_PRIVATE).getString("preferredName", "");
        var detail = new StringBuilder();
        if (!name.isEmpty()) detail.append("Hi, ").append(name).append(".\n");
        detail.append(deadlineReply(now).answer()).append("\nThis week, ").append(progressSummary(week));
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED) {
            var entries = calendarBusy(now);
            if (entries != null) {
                entries.stream().map(row -> row.start().atZone(now.getZone()))
                    .filter(start -> !start.isBefore(now) && start.toLocalDate().equals(now.toLocalDate())
                        && !start.toLocalTime().equals(LocalTime.MIDNIGHT)).min(ZonedDateTime::compareTo)
                    .ifPresent(start -> detail.append("\nYour next busy calendar block begins at ")
                        .append(start.format(DateTimeFormatter.ofPattern("h:mm a"))).append("."));
            }
        }
        var slot = firstFocus(false);
        if (slot != null) detail.append("\n").append(focusLabel(slot));
        var overlaps = calendarConflicts(now);
        if (!overlaps.isEmpty()) detail.append("\nReview ").append(overlaps.size()).append(" calendar conflicts in your focus plan.");
        return detail.toString();
    }

    private void showMorning() {
        var now = ZonedDateTime.now();
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Start my day").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addText(content, morningBrief(now), 16, INK, false);
        var prep = suggestPrep(AssistantCommand.parse("I have thirty minutes"));
        addText(content, prep.answer(), 15, MUTED, false);
        if (prep.action() != null) addButton(content, prep.actionLabel(), true, () -> { dialog.dismiss(); prep.action().run(); });
        addCalendarAccess(content, dialog, this::showMorning);
        if (!calendarConflicts(now).isEmpty()) addButton(content, "Review conflicts", false, () -> {
            dialog.dismiss();
            showCalendarConflicts();
        });
        addButton(content, "Open today’s plan", false, () -> { dialog.dismiss(); showDailyPlan(); });
        dialog.show();
    }

    private List<JSONObject> calendarConflicts(ZonedDateTime now) {
        return CalendarFocus.conflicts(this, now, focus, activeSession().optString("focusId"));
    }

    private void showCalendarConflicts() {
        var now = ZonedDateTime.now();
        var conflicts = calendarConflicts(now);
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Calendar conflicts").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        if (conflicts.isEmpty()) {
            addText(content, "No overlaps found in your upcoming tracked focus blocks.", 16, INK, false);
            addCalendarAccess(content, dialog, this::showCalendarConflicts);
        }
        for (var row : conflicts) {
            var request = focusRequest(row);
            String id = row.optString("id");
            var card = card(content, Color.WHITE);
            addText(card, request.title() + "\n" + request.step().label() + "\n" + formatSlot(
                Instant.ofEpochMilli(row.optLong("start")).atZone(now.getZone())), 16, INK, true);
            var busy = focusBusy(now, id);
            var replacements = busy == null ? java.util.Collections.<ZonedDateTime>emptyList()
                : Planner.alternatives(now, request.cutoff(), request.step().minutes(), busy, planningHours());
            if (replacements.isEmpty()) addText(card, "No replacement of this length fits before the cutoff.", 15, MUTED, false);
            for (var replacement : replacements) {
                addButton(card, "Review " + formatSlot(replacement), false, () -> {
                    dialog.dismiss();
                    showFocusDraft(new FocusDraft(request, replacement, id), this::showCalendarConflicts);
                });
            }
            if (busy != null && request.step().minutes() > 15) addButton(card, "Find a shorter block", false, () -> {
                var step = Planner.fit(request.step(), 15, 3);
                var shorter = new Planner.Request(request.id(), request.title(), step, request.cutoff());
                var slot = Planner.firstSlotBefore(ZonedDateTime.now(), shorter.cutoff(), step.minutes(), busy, planningHours());
                if (slot == null) {
                    Toast.makeText(this, "No shorter block fits before the cutoff.", Toast.LENGTH_LONG).show();
                    return;
                }
                dialog.dismiss();
                showFocusDraft(new FocusDraft(shorter, slot, id), this::showCalendarConflicts);
            });
        }
        dialog.show();
    }

    private FocusDraft firstFocus(boolean weekly) {
        var now = ZonedDateTime.now();
        var busy = readCalendar(now);
        if (busy == null) return null;
        var requests = weekly ? weeklyRequests(now, selectedWeeklyGoal()) : dailyRequests(now);
        var blocks = weekly ? Planner.week(now, requests, busy, planningHours()) : Planner.today(now, requests, busy, planningHours());
        return blocks.stream().filter(block -> block.start() != null).min(Comparator.comparing(Planner.Block::start))
            .map(block -> new FocusDraft(block.request(), block.start(), "")).orElse(null);
    }

    private FocusDraft nextTrackedFocus() {
        long now = System.currentTimeMillis();
        return focus.stream().filter(row -> row.optLong("doneAt") == 0 && row.optLong("end") > now)
            .min(Comparator.comparingLong(row -> row.optLong("start"))).map(row ->
                new FocusDraft(focusRequest(row), Instant.ofEpochMilli(row.optLong("start")).atZone(ZoneId.systemDefault()),
                    row.optString("id"))).orElse(null);
    }

    private void showReplan() {
        var now = ZonedDateTime.now();
        var missed = focus.stream().filter(row -> row.optLong("doneAt") == 0 && row.optLong("end") <= now.toInstant().toEpochMilli())
            .max(Comparator.comparingLong(row -> row.optLong("end"))).orElse(null);
        if (missed == null) {
            if (activeOpportunities().isEmpty()) showWeek();
            else chooseDeadlineRescue();
            return;
        }
        var request = focusRequest(missed);
        var busy = focusBusy(now, missed.optString("id"));
        var start = busy == null ? null : Planner.firstSlotBefore(now, request.cutoff(), request.step().minutes(), busy, planningHours());
        if (start != null) {
            showFocusDraft(new FocusDraft(request, start, missed.optString("id")), this::showFocusBlocks);
        } else {
            new AlertDialog.Builder(this).setTitle("No replacement block found")
                .setMessage("Check calendar access and the cutoff, or review the rest of your week.")
                .setPositiveButton("Open weekly plan", (d, which) -> showWeek())
                .setNegativeButton("Close", null).show();
        }
    }

    private FocusDraft suggestFocus(Planner.Request request, LocalDate date, String existingId) {
        return suggestFocus(request, date, existingId, LocalTime.MIDNIGHT);
    }

    private FocusDraft suggestFocus(Planner.Request request, LocalDate date, String existingId, LocalTime earliest) {
        var now = ZonedDateTime.now();
        var busy = focusBusy(now, existingId);
        if (busy == null || date.isBefore(now.toLocalDate()) || !date.isBefore(now.toLocalDate().plusDays(7))) return null;
        var anchor = date.atTime(earliest).atZone(now.getZone());
        if (anchor.isBefore(now)) anchor = now;
        var slot = Planner.today(anchor, java.util.Collections.singletonList(request), busy, planningHours()).get(0).start();
        return slot == null ? null : new FocusDraft(request, slot, existingId);
    }

    private String focusLabel(FocusDraft draft) {
        return draft.request().title() + "\n" + draft.request().step().label() + " · "
            + draft.request().step().minutes() + " min\n" + formatSlot(draft.start());
    }

    private void showFocusDraft(FocusDraft draft, Runnable after) {
        var request = draft.request();
        var dialog = new AlertDialog.Builder(this).setTitle("Review focus block").setMessage(focusLabel(draft))
            .setPositiveButton(draft.existingId().isEmpty() ? "Track block" : "Save move", (d, which) -> {
                if (!trackFocus(draft).isEmpty()) after.run();
            })
            .setNegativeButton("Cancel", null);
        if (draft.existingId().isEmpty()) dialog.setNeutralButton("Review in calendar", (d, which) ->
            insertBlock(request.title(), request.step(), draft.start()));
        dialog.show();
    }

    private JSONObject focusRow(String id) {
        return focus.stream().filter(row -> id.equals(row.optString("id"))).findFirst().orElse(null);
    }

    private Planner.Request focusRequest(JSONObject row) {
        String itemId = row.optString("itemId");
        var item = opportunities.stream().filter(entry -> itemId.equals(entry.optString("id"))).findFirst().orElse(null);
        var step = new Planner.Step(row.optString("step"), (int) ((row.optLong("end") - row.optLong("start")) / 60_000));
        return new Planner.Request(itemId, row.optString("title"), step, item == null ? null : cutoff(item));
    }

    private String trackFocus(FocusDraft draft) {
        var now = ZonedDateTime.now();
        var start = draft.start();
        var request = draft.request();
        var end = start.plusMinutes(request.step().minutes());
        var busy = focusBusy(now, draft.existingId());
        var existing = focusRow(draft.existingId());
        var entry = opportunities.stream().filter(item -> request.id().equals(item.optString("id"))).findFirst().orElse(null);
        var currentCutoff = entry == null ? request.cutoff() : cutoff(entry);
        if (busy == null || !draft.existingId().isEmpty() && (existing == null || existing.optLong("doneAt") != 0)
            || start.isBefore(now) || end.toLocalTime().isAfter(planningHours().close(start.toLocalDate()))
            || entry != null && !active(entry) || currentCutoff != null && end.toInstant().isAfter(currentCutoff)
            || busy.stream().anyMatch(event -> event.start().isBefore(end.toInstant()) && event.end().isAfter(start.toInstant()))) {
            Toast.makeText(this, "That block is no longer available. Check the plan again.", Toast.LENGTH_LONG).show();
            return "";
        }
        var row = existing == null ? new JSONObject() : existing;
        put(row, "title", request.title());
        put(row, "itemId", request.id());
        put(row, "step", request.step().label());
        put(row, "start", start.toInstant().toEpochMilli());
        put(row, "end", end.toInstant().toEpochMilli());
        DeskData.touch(row);
        if (existing == null) focus.add(row);
        save("focus", focus);
        render();
        return row.optString("id");
    }

    private void showFocusBlocks() {
        var content = dialogBody();
        var dialog = new AlertDialog.Builder(this).setTitle("Tracked focus blocks").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        var rows = new ArrayList<>(focus);
        rows.sort(Comparator.comparingLong((JSONObject row) -> row.optLong("start")).reversed());
        for (var row : rows) {
            boolean done = row.optLong("doneAt") != 0;
            var request = focusRequest(row);
            var start = Instant.ofEpochMilli(row.optLong("start")).atZone(ZoneId.systemDefault());
            var card = card(content, Color.WHITE);
            addText(card, (done ? "Done · " : "") + focusLabel(new FocusDraft(request, start, row.optString("id"))),
                16, INK, false);
            if (done) {
                addButton(card, "Reopen block", false, () -> updateFocusStatus(row, 0, dialog));
                continue;
            }
            if (request.cutoff() != null && start.plusMinutes(request.step().minutes()).toInstant().isAfter(request.cutoff())) {
                addText(card, "This block is after the current prep cutoff.", 15, MUTED, false);
            }
            addFocusTimer(card, dialog, row, request);
            addButton(card, "Mark block done", false, () -> updateFocusStatus(row, System.currentTimeMillis(), dialog));
            addButton(card, "Move to tomorrow", false, () -> {
                var draft = suggestFocus(request, LocalDate.now().plusDays(1), row.optString("id"));
                if (draft == null) {
                    Toast.makeText(this, "No checked slot fits tomorrow. Check your calendar and cutoff.", Toast.LENGTH_LONG).show();
                    return;
                }
                dialog.dismiss();
                showFocusDraft(draft, this::showFocusBlocks);
            });
            if (!start.isBefore(ZonedDateTime.now())) addButton(card, "Review in calendar", false,
                () -> insertBlock(request.title(), request.step(), start));
        }
        dialog.show();
    }

    private void updateFocusStatus(JSONObject row, long stamp, AlertDialog dialog) {
        put(row, "doneAt", stamp);
        DeskData.touch(row);
        save("focus", focus);
        dialog.dismiss();
        showFocusBlocks();
    }

    private void addFocusTimer(LinearLayout card, AlertDialog dialog, JSONObject row, Planner.Request request) {
        var task = allWorkTasks().stream().filter(name -> WorkList.itemId(name).equals(request.id())).findFirst().orElse(null);
        if (task != null) {
            addButton(card, "Start focus timer", true, () -> {
                dialog.dismiss();
                startSession(workTask(task), new Planner.Step("Work on this task", 25), request.step(), false, row.optString("id"));
            });
            return;
        }
        var opportunity = activeOpportunities().stream().filter(item -> item.optString("id").equals(request.id())
            && completed(item) < Planner.steps(item.optString("type")).size()).findFirst().orElse(null);
        var goal = goals.stream().filter(item -> item.optString("id").equals(request.id()) && !item.optBoolean("done"))
            .findFirst().orElse(null);
        if (opportunity == null && goal == null) return;
        var full = opportunity == null ? goalStep(goal) : nextStep(opportunity);
        String label = request.step().label();
        if (!label.equals(full.label()) && !label.equals("Start with a rough pass: " + full.label())) return;
        addButton(card, "Start focus timer", true, () -> {
            dialog.dismiss();
            startSession(opportunity == null ? goal : opportunity, full, request.step(), opportunity == null, row.optString("id"));
        });
    }

    private JSONObject selectedWeeklyGoal() {
        String preferred = getPreferences(MODE_PRIVATE).getString("weeklyGoal", "");
        JSONObject first = null;
        for (JSONObject goal : goals) {
            if (goal.optBoolean("done")) continue;
            if (goal.optString("id").equals(preferred)) return goal;
            if (first == null) first = goal;
        }
        return first;
    }

    private List<Planner.Request> weeklyRequests(ZonedDateTime now, JSONObject goal) {
        List<Planner.Request> requests = new ArrayList<>();
        opportunities.stream().filter(item -> item.optString("state").equals("Committed"))
            .filter(item -> completed(item) < Planner.steps(item.optString("type")).size())
            .filter(item -> cutoff(item) == null || cutoff(item).isAfter(now.toInstant()))
            .sorted(Comparator.comparing(item -> cutoff(item) == null ? Instant.MAX : cutoff(item)))
            .limit(2).forEach(item -> requests.add(new Planner.Request(item.optString("id"), item.optString("title"),
                nextStep(item), cutoff(item))));
        if (goal != null) requests.add(new Planner.Request(goal.optString("id"), goal.optString("title"), goalStep(goal), null));
        return requests;
    }

    private Planner.Step nextStep(JSONObject item) {
        return remainingPrep(item).get(0).step();
    }

    private void setPrepProgress(JSONObject item, int count) {
        JSONArray previous = item.optJSONArray("stepCompletedAt");
        int before = completed(item);
        var dates = new JSONArray();
        for (int i = 0; i < count; i++) {
            dates.put(i >= before ? System.currentTimeMillis() : previous == null ? 0L : previous.optLong(i));
        }
        put(item, "stepCompletedAt", dates);
        put(item, "completed", count);
        DeskData.touch(item);
    }

    private Planner.Step goalStep(JSONObject goal) {
        return new Planner.Step(goal.optString("week"), 25);
    }

    private void showPrivateAccount() {
        var prefs = DeskData.prefs(this);
        var body = dialogBody();
        addText(body, "Pair with Juno on your Mac. Work lists, goals, opportunities and focus progress sync while both apps are open and on the same private network.", 16, INK, false);
        addText(body, "Mood check-ins, notes, Gemini settings and voice profiles stay outside account sync.", 15, MUTED, false);
        boolean connected = prefs.contains("privateSyncToken");
        if (connected) addText(body, accountStatus, 15, ACCENT, true);
        var field = field(body, "Pairing code from your Mac", "");
        field.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        var dialog = formDialog("Private account sync", body);
        if (connected) addButton(body, "Wake my Mac", true, () -> {
            dialog.dismiss();
            wakeMyMac();
        });
        if (connected) addButton(body, "Ask Mac to prepare my plan", true, () -> {
            dialog.dismiss();
            requestMacPlanBrief(text -> new AlertDialog.Builder(this).setTitle("Plan brief from your Mac")
                .setMessage(text).setPositiveButton("Done", null).show());
        });
        if (connected) addButton(body, "Mac scheduled jobs", false, () -> {
            dialog.dismiss();
            showMacPlanJobs();
        });
        if (connected) addButton(body, "Disconnect this phone", false, () -> {
            accountGeneration++;
            accountStatus = "Ready to sync.";
            prefs.edit().remove("awayHost").remove("waitingJobs").remove("privateSyncToken").remove("privateSyncIv").remove("privateSyncWakeMac").apply();
            syncHandler.removeCallbacks(syncTick);
            dialog.dismiss();
        });
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setText("Connect");
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String code = value(field);
            final PrivateSync host;
            try { host = PrivateSync.parse(code); }
            catch (IllegalArgumentException error) {
                field.setError("Paste the pairing code shown in Juno on your Mac.");
                return;
            }
            int generation = ++accountGeneration;
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(false);
            new Thread(() -> {
                try {
                    var existing = host.request(null);
                    runOnUiThread(() -> {
                        if (isDestroyed() || generation != accountGeneration) return;
                        try {
                            var edit = prefs.edit();
                            ResearchClient.storeSecret(edit, PrivateSync.SECRET, code);
                            edit.remove("privateSyncWakeMac").remove("awayHost").remove("waitingJobs").remove("seenJobs");
                            if (existing.optBoolean("away")) {
                                edit.putString("awayHost", host.host());
                                getPreferences(MODE_PRIVATE).edit().putString("remoteMacTailscaleAddress", host.host()).apply();
                            }
                            String hardware = existing.optString("wakeMac");
                            if (PrivateSync.validWakeMac(hardware)) edit.putString("privateSyncWakeMac", hardware);
                            edit.apply();
                            applyHandoff(existing, false);
                            String androidWork = existing.optJSONObject("workLists") == null ? "" :
                                existing.optJSONObject("workLists").optString("android");
                            var tasks = new java.util.LinkedHashSet<>(workTasks());
                            tasks.addAll(WorkList.lines(androidWork));
                            getPreferences(MODE_PRIVATE).edit().putString("workList", String.join("\n", tasks)).apply();
                            accountStatus = "Connected to your Mac.";
                            dialog.dismiss();
                            syncAccount();
                            handoffMessage("Private account connected. Check Workload manager for Mac tasks.");
                        } catch (Exception error) {
                            field.setError("Couldn’t store the pairing code securely.");
                            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(true);
                        }
                    });
                } catch (Exception error) {
                    runOnUiThread(() -> {
                        if (isDestroyed() || generation != accountGeneration || !dialog.isShowing()) return;
                        field.setError("Couldn’t reach your Mac. Check the code and connect Tailscale for Away Mode or use your Mac’s Wi-Fi for local pairing.");
                        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(true);
                    });
                }
            }, "juno-pair").start();
        });
    }

    private void syncAccount() {
        syncHandler.removeCallbacks(syncTick);
        if (!accountForeground || isDestroyed() || !DeskData.prefs(this).contains("privateSyncToken")) return;
        syncHandler.postDelayed(syncTick, 12_000);
        if (accountBusy) return;
        int generation = accountGeneration;
        String outgoing = handoffSnapshot(false, null).toString();
        accountBusy = true;
        new Thread(() -> {
            try {
                var host = pairedHost();
                var result = host.request(new JSONObject(outgoing));
                if (host.host().startsWith("100.") && generation == accountGeneration) {
                    flushWaitingJobs(host, generation);
                }
                runOnUiThread(() -> {
                    if (isDestroyed() || generation != accountGeneration) return;
                    accountStatus = host.host().startsWith("100.") ? "Away Mode · synced over Tailscale" : "Connected to your Mac. Progress is up to date.";
                    var completed = result.optJSONArray("completedJobs");
                    if (completed != null) {
                        var prefs = DeskData.prefs(this);
                        var seen = prefs.getStringSet("seenJobs", java.util.Collections.emptySet());
                        var ids = new java.util.HashSet<String>();
                        for (int i = 0; i < completed.length(); i++) ids.add(completed.optString(i));
                        if (!seen.containsAll(ids)) Toast.makeText(this,
                            "Mac job finished · See Remote laptop → View Mac jobs", Toast.LENGTH_LONG).show();
                        prefs.edit().putStringSet("seenJobs", ids).apply();
                    }
                    String hardware = result.optString("wakeMac");
                    if (PrivateSync.validWakeMac(hardware)) {
                        DeskData.prefs(this).edit().putString("privateSyncWakeMac", hardware).apply();
                    }
                    var lists = result.optJSONObject("workLists");
                    String work = lists == null ? "" : lists.optString("mac");
                    String oldWork = getPreferences(MODE_PRIVATE).getString("macWorkList", "");
                    var macSessions = new JSONArray();
                    var rows = result.optJSONArray("sessions");
                    for (int i = 0; rows != null && i < rows.length(); i++) {
                        var row = rows.optJSONObject(i);
                        if (row != null && "Mac focus".equals(row.optString("type"))) macSessions.put(row);
                    }
                    if (!oldWork.equals(work) || !lastMacSessions.equals(macSessions.toString())) {
                        lastMacSessions = macSessions.toString();
                        var incoming = new JSONObject();
                        put(incoming, "workLists", new JSONObject());
                        put(incoming.optJSONObject("workLists"), "mac", work);
                        put(incoming, "sessions", macSessions);
                        applyHandoff(incoming, false);
                    }
                });
            } catch (Exception error) {
                runOnUiThread(() -> {
                    if (generation == accountGeneration) accountStatus = "Mac is offline or unreachable. Your changes are saved on this phone.";
                });
            } finally {
                runOnUiThread(() -> accountBusy = false);
            }
        }, "juno-sync").start();
    }

    private void requestMacPlanBrief(java.util.function.Consumer<String> showResult) {
        if (!DeskData.prefs(this).contains("privateSyncToken")) {
            showResult.accept("Connect to your Mac in Private account sync first.");
            return;
        }
        int generation = accountGeneration;
        new Thread(() -> {
            String text;
            try {
                var host = pairedHost();
                text = host.planBrief();
            } catch (Exception error) {
                text = "Couldn’t get a plan brief. Check that Juno is awake and connected to your private network.";
            }
            String result = text;
            runOnUiThread(() -> {
                if (!isDestroyed() && generation == accountGeneration) showResult.accept(result);
            });
        }, "juno-mac-plan-brief").start();
    }

    private void wakeMyMac() {
        var prefs = DeskData.prefs(this);
        if (!prefs.contains("privateSyncToken")) {
            handoffMessage("Pair with Juno before waking your Mac.");
            return;
        }
        String hardware = prefs.getString("privateSyncWakeMac", "");
        if (!PrivateSync.validWakeMac(hardware)) {
            handoffMessage("Open Juno on the Mac and let private sync finish once on this phone.");
            return;
        }
        int generation = accountGeneration;
        var network = getSystemService(android.net.ConnectivityManager.class);
        Toast.makeText(this, "Checking whether your Mac wakes…", Toast.LENGTH_SHORT).show();
        new Thread(() -> {
            boolean ready = false;
            boolean sent = false;
            try {
                var host = pairedHost();
                host.wake(network, hardware);
                sent = true;
                long deadline = android.os.SystemClock.elapsedRealtime() + 30_000;
                do {
                    try {
                        host.request(null);
                        ready = true;
                        break;
                    } catch (Exception offline) {
                        Thread.sleep(1_500);
                    }
                } while (android.os.SystemClock.elapsedRealtime() < deadline);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            } catch (Exception unavailable) {
                // The message below distinguishes a local-network failure from an unanswered wake.
            }
            boolean awake = ready;
            boolean wakeSent = sent;
            runOnUiThread(() -> {
                if (isDestroyed() || generation != accountGeneration) return;
                if (awake) {
                    Toast.makeText(this, "Mac is reachable. Choose a job to send.", Toast.LENGTH_SHORT).show();
                    showMacPlanJobs();
                } else {
                    handoffMessage(wakeSent
                        ? "Wake sent, but Juno on the Mac did not respond. Check the Mac’s Wake for network access setting and its connection."
                        : "Couldn’t send the wake signal. Connect this phone to the paired Mac’s local network.");
                }
            });
        }, "juno-wake-mac").start();
    }

    private void showMacPlanJobs() {
        if (!DeskData.prefs(this).contains("privateSyncToken")) {
            handoffMessage("Pair with Juno before scheduling jobs on your Mac.");
            return;
        }
        int generation = accountGeneration;
        new Thread(() -> {
            String status;
            try {
                var host = pairedHost();
                var jobs = host.planJobs();
                var lines = new ArrayList<String>();
                for (int i = jobs.length() - 1; i >= Math.max(0, jobs.length() - 6); i--) {
                    var job = jobs.getJSONObject(i);
                    var when = java.text.DateFormat.getDateTimeInstance().format(new java.util.Date(job.getLong("due")));
                    lines.add(job.optString("title", "Plan brief") + " · " + when + "\n"
                        + job.optString("result", "Queued on your Mac"));
                }
                status = lines.isEmpty() ? "No jobs have been sent to this Mac." : String.join("\n\n", lines);
            } catch (Exception error) {
                status = "Couldn’t read Mac jobs. Check that Juno is awake and reachable.";
            }
            String result = status;
            runOnUiThread(() -> {
                if (isDestroyed() || generation != accountGeneration) return;
                var body = dialogBody();
                addText(body, result, 15, INK, false);
                new AlertDialog.Builder(this).setTitle("Mac jobs").setView(scroll(body))
                    .setPositiveButton("Send a job", (dialog, which) -> chooseMacJob())
                    .setNegativeButton("Close", null).show();
            });
        }, "juno-mac-plan-jobs").start();
    }

    private void chooseMacJob() {
        if (!DeskData.prefs(this).contains("privateSyncToken")) {
            handoffMessage("Pair with Juno before sending jobs to your Mac.");
            return;
        }
        String[] labels = {"Prepare my plan brief", "Open Calculator", "Open Calendar", "Open Notes", "Open Reminders"};
        String[] apps = {null, "calculator", "calendar", "notes", "reminders"};
        new AlertDialog.Builder(this).setTitle("What should your Mac do?")
            .setItems(labels, (dialog, item) -> confirmMacJob(labels[item], apps[item]))
            .setNegativeButton("Cancel", null).show();
    }

    private void confirmMacJob(String title, String app) {
        if (!DeskData.prefs(this).contains("privateSyncToken")) {
            handoffMessage("Pair with Juno before sending jobs to your Mac.");
            return;
        }
        new AlertDialog.Builder(this).setTitle(title)
            .setMessage("Your paired Mac runs this when Juno is awake and connected.")
            .setPositiveButton("Send now", (dialog, which) -> sendMacJob(System.currentTimeMillis(), app))
            .setNeutralButton("Schedule", (dialog, which) -> scheduleMacJob(app))
            .setNegativeButton("Cancel", null).show();
    }

    private void scheduleMacJob(String app) {
        var initial = LocalDateTime.now().plusHours(1);
        new DatePickerDialog(this, (datePicker, year, month, day) ->
            new android.app.TimePickerDialog(this, (timePicker, hour, minute) -> {
                long due = LocalDateTime.of(year, month + 1, day, hour, minute).atZone(ZoneId.systemDefault())
                    .toInstant().toEpochMilli();
                if (due <= System.currentTimeMillis()) {
                    handoffMessage("Choose a future time for the Mac job.");
                    return;
                }
                sendMacJob(due, app);
            }, initial.getHour(), initial.getMinute(), android.text.format.DateFormat.is24HourFormat(this)).show(),
            initial.getYear(), initial.getMonthValue() - 1, initial.getDayOfMonth()).show();
    }

    private PrivateSync pairedHost() throws Exception {
        String code = ResearchClient.loadSecret(this, PrivateSync.SECRET);
        String ip = DeskData.prefs(this).getString("awayHost", "");
        return ip.isEmpty() ? PrivateSync.parse(code) : awayRoute(PrivateSync.parse(code), ip);
    }

    private static PrivateSync awayRoute(PrivateSync original, String ip) {
        if (!isTailscaleMacAddress(ip) || ip.endsWith(".ts.net")) throw new IllegalArgumentException();
        return new PrivateSync(ip, original.port(), original.fingerprint(), original.token());
    }

    // Probe the saved, certificate-pinned route without changing it or submitting a job.
    private void checkMacService() {
        int generation = accountGeneration;
        Toast.makeText(this, "Checking Juno on your Mac…", Toast.LENGTH_SHORT).show();
        new Thread(() -> {
            String result;
            try {
                var host = pairedHost();
                var state = RemoteLink.check(() -> host.request(null));
                String route = state.optBoolean("away") ? "Away Mode" : "Local network";
                String power = state.optString("power", "");
                int battery = state.optInt("battery", -1);
                if (battery >= 0 && battery <= 100) power += " " + battery + "%";
                String jobs = state.optBoolean("desktopJobs")
                    ? "The Mac accepts app jobs. Check Mac jobs for each result."
                    : "Sync is available. Opening Mac apps is unavailable.";
                result = route + " · connected" + (power.isBlank() ? "" : " · " + power.trim()) + "\n" + jobs;
            } catch (Exception error) {
                result = "Couldn’t verify the Mac connection. Check the network and pairing. For Away Mode, check Tailscale on both devices. On the Mac, open Juno and leave it running with the dashboard closed. The wake listener alone cannot receive phone jobs.";
            }
            String report = result;
            runOnUiThread(() -> {
                if (generation != accountGeneration || isDestroyed() || isFinishing()) return;
                new AlertDialog.Builder(this).setTitle("Mac connection").setMessage(report)
                    .setPositiveButton("Done", null)
                    .setNeutralButton("Check again", (dialog, which) -> checkMacService()).show();
            });
        }, "juno-mac-status").start();
    }

    private void checkAway(String ip) {
        int generation = accountGeneration;
        Toast.makeText(this, "Checking paired Mac…", Toast.LENGTH_SHORT).show();
        new Thread(() -> {
            try {
                var host = awayRoute(PrivateSync.parse(ResearchClient.loadSecret(this, PrivateSync.SECRET)), ip);
                var result = RemoteLink.check(() -> host.request(null));
                if (!result.optBoolean("away")) throw new java.io.IOException();
                boolean supportsJobs = result.optBoolean("desktopJobs");
                String power = result.optString("power", "") + (result.has("battery") && !result.isNull("battery")
                    ? " · " + result.optInt("battery") + "%" : "");
                runOnUiThread(() -> {
                    if (generation != accountGeneration || isDestroyed()) return;
                    accountGeneration++;
                    DeskData.prefs(this).edit().putString("awayHost", ip).apply();
                    getPreferences(MODE_PRIVATE).edit().putString("remoteMacTailscaleAddress", ip).apply();
                    accountStatus = "Connected through Tailscale";
                    syncAccount();
                    handoffMessage("Away Mode connected · " + power + (supportsJobs ? "\nYou can now send Mac jobs." : "\nSync available. Mac app jobs unavailable."));
                });
            } catch (Exception ex) {
                runOnUiThread(() -> {
                    if (generation == accountGeneration && !isDestroyed())
                        handoffMessage("Couldn’t verify the paired Mac. Check Tailscale, Mac Away Mode and the IP. Your existing route is unchanged.");
                });
            }
        }, "juno-away-check").start();
    }

    private void flushWaitingJobs(PrivateSync host, int generation) {
        var prefs = DeskData.prefs(this);
        for (String entry : prefs.getStringSet("waitingJobs", java.util.Collections.emptySet())) {
            if (generation != accountGeneration) return;
            try {
                var job = new JSONObject(entry);
                boolean expired = System.currentTimeMillis() > job.getLong("expires");
                if (!expired) host.scheduleMacJob(job.getString("id"), job.getLong("due"), job.optString("app", null));
                runOnUiThread(() -> {
                    if (generation != accountGeneration) return;
                    var left = new java.util.HashSet<>(prefs.getStringSet("waitingJobs", java.util.Collections.emptySet()));
                    left.remove(entry);
                    prefs.edit().putStringSet("waitingJobs", left).apply();
                    Toast.makeText(this, expired ? "Mac retry expired." : "Job delivered to Mac.", Toast.LENGTH_SHORT).show();
                });
            } catch (Exception offline) { return; }
        }
    }

    private void sendMacJob(long due, String app) {
        int generation = accountGeneration;
        String id = java.util.UUID.randomUUID().toString();
        new Thread(() -> {
            try {
                var host = pairedHost();
                if (generation != accountGeneration) return;
                host.scheduleMacJob(id, due, app);
                runOnUiThread(() -> {
                    if (!isDestroyed() && generation == accountGeneration) handoffMessage("Job queued. Open Mac jobs to check the result.");
                });
            } catch (Exception error) {
                runOnUiThread(() -> {
                    if (isDestroyed() || generation != accountGeneration) return;
                    var prefs = DeskData.prefs(this);
                    if (!prefs.contains("awayHost")) { handoffMessage("Couldn’t confirm delivery. Check Mac jobs and your connection."); return; }
                    new AlertDialog.Builder(this).setTitle("Delivery unconfirmed")
                        .setMessage("Retry for up to one hour while Juno is open on your phone? A late job can run as soon as your Mac reconnects.")
                        .setNegativeButton("Cancel", null).setPositiveButton("Retry automatically", (dialog, which) -> {
                            if (generation != accountGeneration) return;
                            var waiting = new java.util.HashSet<>(prefs.getStringSet("waitingJobs", java.util.Collections.emptySet()));
                            if (waiting.size() >= 20) { handoffMessage("Phone queue is full."); return; }
                            var job = new JSONObject();
                            put(job, "id", id);
                            put(job, "due", due);
                            put(job, "expires", System.currentTimeMillis() + 3600000L);
                            if (app != null) put(job, "app", app);
                            waiting.add(job.toString());
                            prefs.edit().putStringSet("waitingJobs", waiting).apply();
                            handoffMessage("Saved on phone. Keep Juno open to retry.");
                        }).show();
                });
            }
        }, "juno-send-mac-job").start();
    }

    private void showHandoff() {
        LinearLayout content = dialogBody();
        addText(content, "Export to a folder both devices can open. On Mac, choose Connect phone and select the same file.", 16, INK, false);
        addText(content, "Handoffs carry your work list, opportunities, goals, tracked focus blocks, targets, and session history. Imports merge newer edits by item.", 15, MUTED, false);
        var mood = new android.widget.CheckBox(this);
        mood.setText(R.string.include_mood);
        content.addView(mood);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Connect phone / laptop")
            .setView(scroll(content)).setNegativeButton("Close", null).create();
        addButton(content, "Private account sync", true, () -> {
            dialog.dismiss();
            showPrivateAccount();
        });
        addButton(content, "Export handoff file", true, () -> {
            handoffMood = mood.isChecked();
            startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/json")
                .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE, "juno.json"), 11);
            dialog.dismiss();
        });
        addButton(content, "Import edits", false, () -> {
            handoffMood = mood.isChecked();
            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
                .addCategory(Intent.CATEGORY_OPENABLE), 12);
            dialog.dismiss();
        });
        String linked = getPreferences(MODE_PRIVATE).getString("linkedPlan", "");
        addText(content, linked.isEmpty() ? "No shared plan linked on this phone." : "Shared plan linked on this phone.", 15, ACCENT, true);
        if (!linked.isEmpty()) addButton(content, "Refresh linked plan", true, () -> {
            dialog.dismiss();
            importPlan(Uri.parse(linked), mood.isChecked());
        });
        if (!linked.isEmpty()) addButton(content, "Transfer name and voice", false, () -> {
            dialog.dismiss();
            showProfileTransfer(Uri.parse(linked));
        });
        var linkedUri = Uri.parse(linked);
        if (!linked.isEmpty() && getContentResolver().getPersistedUriPermissions().stream()
            .anyMatch(item -> item.getUri().equals(linkedUri) && item.isWritePermission())) {
            addButton(content, "Update linked plan", false, () -> {
                dialog.dismiss();
                new AlertDialog.Builder(this).setTitle("Update the shared file?")
                    .setMessage("Merge the latest edits from the file, then share your updated opportunities, goals, progress, and focus plan.")
                    .setPositiveButton("Merge and update", (d, which) -> publishPlan(linkedUri, mood.isChecked()))
                    .setNegativeButton("Cancel", null).show();
            });
        }
        addButton(content, linked.isEmpty() ? "Link a shared handoff" : "Change linked handoff", false, () -> {
            handoffMood = mood.isChecked();
            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
                .addCategory(Intent.CATEGORY_OPENABLE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                    | Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION), 14);
            dialog.dismiss();
        });
        if (!linked.isEmpty()) addButton(content, "Unlink handoff", false, () -> {
            forgetLinkedPlan(linked);
            dialog.dismiss();
        });
        if (new java.io.File(getFilesDir(), "handoff-before-update.json").exists()) {
            addButton(content, "Export pre-update recovery copy", false, () -> {
                startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/json")
                    .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE, "juno-recovery.json"), 15);
                dialog.dismiss();
            });
        }
        addButton(content, "Control laptop from phone", false, () -> { dialog.dismiss(); showRemoteLaptop(); });
        dialog.show();
    }

    private void forgetLinkedPlan(String linked) {
        getPreferences(MODE_PRIVATE).edit().remove("linkedPlan").remove("macWorkList").apply();
        if (!linked.isEmpty()) {
            try {
                var uri = Uri.parse(linked);
                for (var permission : getContentResolver().getPersistedUriPermissions()) {
                    if (!permission.getUri().equals(uri)) continue;
                    int access = (permission.isReadPermission() ? Intent.FLAG_GRANT_READ_URI_PERMISSION : 0)
                        | (permission.isWritePermission() ? Intent.FLAG_GRANT_WRITE_URI_PERMISSION : 0);
                    getContentResolver().releasePersistableUriPermission(uri, access);
                    break;
                }
            } catch (SecurityException ignored) {
                // The document provider may already have revoked access.
            }
        }
    }

    private void showProfileTransfer(Uri uri) {
        String name = getPreferences(MODE_PRIVATE).getString("preferredName", "");
        boolean writable = getContentResolver().getPersistedUriPermissions().stream()
            .anyMatch(item -> item.getUri().equals(uri) && item.isWritePermission());
        var dialog = new AlertDialog.Builder(this).setTitle("Transfer name and voice")
            .setMessage("Share your enrolled profile with the other device using an encrypted copy in your linked plan. Enter the transfer code on the receiving device.")
            .setPositiveButton("Use transfer code", (d, which) -> enterProfileCode(uri))
            .setNegativeButton("Cancel", null);
        if (writable && ownerVoice.enrolled() && !name.isEmpty()) {
            dialog.setNeutralButton("Share my profile", (d, which) -> shareProfile(uri, name));
        }
        dialog.show();
    }

    private void shareProfile(Uri uri, String name) {
        String code = SharedProfile.newCode();
        String enrollment = DeskData.prefs(this).getString(OwnerVoice.PROFILE, "[]");
        if (!PUBLISHING_PLAN.compareAndSet(false, true)) {
            handoffMessage("The shared plan is already updating.");
            return;
        }
        new Thread(() -> {
            try (var input = getContentResolver().openInputStream(uri)) {
                var file = Handoff.read(input);
                String expected = file.toString();
                file.put(SharedProfile.FIELD, new SharedProfile(name, new JSONArray(enrollment)).seal(code));
                writeLinkedPlan(uri, expected, file.toString(), () -> showProfileCode(code), "Couldn’t share your profile.");
            } catch (java.io.IOException | java.security.GeneralSecurityException | JSONException | SecurityException error) {
                finishPublish("Couldn’t share your profile. Check your enrollment and the linked file.");
            }
        }, "desk-profile-share").start();
    }

    private void showProfileCode(String code) {
        var content = dialogBody();
        addText(content, "On your Mac, open Connect phone → Transfer name and voice → Use transfer code.", 16, INK, false);
        var text = addText(content, code, 20, INK, true);
        text.setTextIsSelectable(true);
        new AlertDialog.Builder(this).setTitle("Your transfer code").setView(content)
            .setPositiveButton("Done", null).show();
    }

    private void enterProfileCode(Uri uri) {
        var content = dialogBody();
        var code = field(content, "Transfer code", "");
        code.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        var dialog = new AlertDialog.Builder(this).setTitle("Use transfer code").setView(content)
            .setPositiveButton("Use profile", null).setNegativeButton("Cancel", null).create();
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String entered = value(code);
            if (!entered.matches("[A-Za-z0-9_-]{22}")) {
                code.setError("Enter the 22-character transfer code.");
                return;
            }
            dialog.dismiss();
            new Thread(() -> {
                try (var input = getContentResolver().openInputStream(uri)) {
                    var file = Handoff.read(input);
                    if (!file.has(SharedProfile.FIELD)) {
                        handoffMessage("No shared profile yet. Share it on your Mac and wait for the linked file to sync.");
                        return;
                    }
                    var profile = SharedProfile.open(file.getString(SharedProfile.FIELD), entered);
                    runOnUiThread(() -> {
                        if (isDestroyed() || !uri.toString().equals(getPreferences(MODE_PRIVATE).getString("linkedPlan", ""))) return;
                        new AlertDialog.Builder(this).setTitle("Use profile for " + profile.name() + "?")
                            .setMessage("This sets the assistant’s name for you and replaces any voice enrollment on this phone.")
                            .setPositiveButton("Use profile", (d, which) -> {
                                getPreferences(MODE_PRIVATE).edit().putString("preferredName", profile.name())
                                    .putString(OwnerVoice.PROFILE, profile.embeddings().toString()).apply();
                                render();
                                handoffMessage("Name and voice profile ready on this phone. Use English for voice matching.");
                            }).setNegativeButton("Cancel", null).show();
                    });
                } catch (java.io.IOException | java.security.GeneralSecurityException | JSONException | IllegalArgumentException | SecurityException error) {
                    handoffMessage("Couldn’t open the profile. Check the code and wait for the linked file to sync.");
                }
            }, "desk-profile-import").start();
        });
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == LINK_VOICE_NOTES) {
            if (result == RESULT_OK && data != null && data.getData() != null) {
                Uri uri = data.getData();
                int access = Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
                if ((data.getFlags() & access) != access) {
                    handoffMessage("Choose a folder that allows reading and writing.");
                    return;
                }
                try {
                    getContentResolver().takePersistableUriPermission(uri, access);
                    linkNotesFolder(uri.toString());
                    VoiceNotes.refresh(this, success -> handoffMessage(success
                        ? "Voice notes folder synced." : "Couldn’t sync voice notes. Check the folder connection."));
                } catch (SecurityException error) {
                    handoffMessage("This provider couldn’t keep the notes folder linked.");
                }
            }
            return;
        }
        if (request == SCAN_ENGLISH_IMAGE || request == SCAN_HINDI_IMAGE) {
            if (result == RESULT_OK && data != null && data.getData() != null) {
                scanImage(data.getData(), request == SCAN_HINDI_IMAGE);
            }
            return;
        }
        if (request == 13) {
            var words = result == RESULT_OK && data != null
                ? data.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS) : null;
            String phrase = VoiceInput.firstWords(words);
            var callback = phoneSpeechResult;
            phoneSpeechResult = null;
            boolean test = phoneSpeechTest;
            phoneSpeechTest = false;
            if (callback != null) callback.accept(phrase);
            else if (!test || !phrase.isEmpty()) showAssistant(phrase, !phrase.isEmpty(), test);
            return;
        }
        if ((request != 11 && request != 12 && request != 14 && request != 15) || result != RESULT_OK || data == null || data.getData() == null) return;
        Uri uri = data.getData();
        boolean includeMood = handoffMood;
        handoffMood = false;
        if (request == 11 || request == 15) {
            byte[] snapshot = handoffSnapshot(includeMood, null)
                .toString().getBytes(java.nio.charset.StandardCharsets.UTF_8);
            new Thread(() -> {
                try {
                    byte[] bytes = snapshot;
                    if (request == 15) {
                        var backup = new android.util.AtomicFile(new java.io.File(getFilesDir(), "handoff-before-update.json"));
                        var recovery = new JSONObject(new String(backup.readFully(), java.nio.charset.StandardCharsets.UTF_8));
                        recovery.remove(SharedProfile.FIELD);
                        bytes = recovery.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8);
                    }
                    if (bytes.length > Handoff.MAX_BYTES) throw new java.io.IOException("File exceeds 4 MB.");
                    try (var output = getContentResolver().openOutputStream(uri, "wt")) {
                        if (output == null) throw new java.io.IOException("File could not be opened.");
                        output.write(bytes);
                    }
                    handoffMessage("Handoff exported.");
                } catch (java.io.IOException | JSONException | SecurityException error) {
                    handoffMessage("Export failed: " + error.getMessage());
                }
            }, "desk-export").start();
        } else importPlan(uri, includeMood, request == 14 ? data.getFlags() &
            (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION) : 0);
    }

    private void importPlan(Uri uri, boolean includeMood) {
        importPlan(uri, includeMood, 0);
    }

    private void importPlan(Uri uri, boolean includeMood, int linkedAccess) {
        new Thread(() -> {
            try (var input = getContentResolver().openInputStream(uri)) {
                JSONObject file = Handoff.read(input);
                runOnUiThread(() -> {
                    if (isDestroyed()) return;
                    if (linkedAccess != 0) {
                        try {
                            getContentResolver().takePersistableUriPermission(uri, linkedAccess);
                            String previous = getPreferences(MODE_PRIVATE).getString("linkedPlan", "");
                            if (!previous.equals(uri.toString())) forgetLinkedPlan(previous);
                            getPreferences(MODE_PRIVATE).edit().putString("linkedPlan", uri.toString()).apply();
                        } catch (SecurityException error) {
                            handoffMessage("This provider can import the file but couldn’t keep it linked.");
                        }
                    }
                    applyHandoff(file, includeMood);
                    handoffMessage("Handoff imported.");
                });
            } catch (java.io.IOException | JSONException | SecurityException error) {
                handoffMessage("Import failed: " + error.getMessage());
            }
        }, "desk-import").start();
    }

    private void publishPlan(Uri uri, boolean includeMood) {
        if (!PUBLISHING_PLAN.compareAndSet(false, true)) {
            handoffMessage("The shared plan is already updating.");
            return;
        }
        new Thread(() -> {
            try {
                JSONObject current;
                try (var input = getContentResolver().openInputStream(uri)) {
                    current = Handoff.read(input);
                }
                runOnUiThread(() -> {
                    if (isDestroyed()) {
                        PUBLISHING_PLAN.set(false);
                        return;
                    }
                    applyHandoff(current, includeMood);
                    var updated = handoffSnapshot(includeMood, current.optJSONObject("workLists"));
                    if (!includeMood && current.optJSONArray("checkIns") != null) put(updated, "checkIns", current.optJSONArray("checkIns"));
                    if (current.has(SharedProfile.FIELD)) put(updated, SharedProfile.FIELD, current.opt(SharedProfile.FIELD));
                    writeLinkedPlan(uri, current.toString(), updated.toString(), () -> handoffMessage("Shared plan updated."),
                        "Shared plan update failed. Your merged plan is saved on this phone.");
                });
            } catch (java.io.IOException | JSONException | SecurityException error) {
                finishPublish("Couldn’t merge the shared plan. " + error.getMessage());
            }
        }, "desk-merge").start();
    }

    private void writeLinkedPlan(Uri uri, String expected, String updated, Runnable success, String failure) {
        new Thread(() -> {
            byte[] bytes = updated.getBytes(java.nio.charset.StandardCharsets.UTF_8);
            try {
                if (bytes.length > Handoff.MAX_BYTES) throw new java.io.IOException("The merged file exceeds 4 MB.");
                if (!expected.equals(updated)) {
                    var backup = new android.util.AtomicFile(new java.io.File(getFilesDir(), "handoff-before-update.json"));
                    var stream = backup.startWrite();
                    try {
                        stream.write(expected.getBytes(java.nio.charset.StandardCharsets.UTF_8));
                        backup.finishWrite(stream);
                    } catch (java.io.IOException error) {
                        backup.failWrite(stream);
                        throw error;
                    }
                    try (var input = getContentResolver().openInputStream(uri)) {
                        if (!Handoff.read(input).toString().equals(expected)) throw new java.io.IOException("The file changed. Try updating again.");
                    }
                    try (var output = getContentResolver().openOutputStream(uri, "wt")) {
                        if (output == null) throw new java.io.IOException("This provider couldn’t write the file.");
                        output.write(bytes);
                    }
                    backup.delete();
                }
                PUBLISHING_PLAN.set(false);
                runOnUiThread(() -> { if (!isDestroyed()) success.run(); });
            } catch (java.io.IOException | JSONException | SecurityException error) {
                finishPublish(failure + " " + error.getMessage());
            }
        }, "desk-publish").start();
    }

    private void finishPublish(String message) {
        PUBLISHING_PLAN.set(false);
        runOnUiThread(() -> {
            if (!isDestroyed()) handoffMessage(message);
        });
    }

    private void handoffMessage(String message) {
        runOnUiThread(() -> Toast.makeText(this, message, Toast.LENGTH_LONG).show());
    }

    private JSONObject handoffSnapshot(boolean includeMood, JSONObject sharedLists) {
        var snapshot = Handoff.snapshot(opportunities, goals, sessions, checkIns, targets, focus, includeMood);
        var lists = new JSONObject();
        if (sharedLists != null && sharedLists.has("mac")) put(lists, "mac", sharedLists.optString("mac"));
        put(lists, "android", getPreferences(MODE_PRIVATE).getString("workList", ""));
        put(snapshot, "workLists", lists);
        return snapshot;
    }

    private record AssistantReply(String answer, String actionLabel, Runnable action) {}

    private AssistantCommand.Capture pendingCapture() {
        var preferences = getPreferences(MODE_PRIVATE);
        String type = preferences.getString("inboxType", "");
        return type.isEmpty() ? null : new AssistantCommand.Capture(type, preferences.getString("inboxTitle", ""));
    }

    private void reviewDeadlineChange(AssistantCommand.DeadlineChange change, String itemId) {
        var candidates = activeOpportunities();
        if (change.type() != null && !change.type().equals("opportunity")) {
            candidates.removeIf(item -> !change.type().equalsIgnoreCase(item.optString("type")));
        }
        var context = candidates.stream().filter(item -> item.optString("id").equals(itemId)).findFirst().orElse(null);
        if (context != null || candidates.size() == 1) {
            reviewDeadlineChange(change, context == null ? candidates.get(0) : context);
        } else if (!candidates.isEmpty()) {
            String[] names = candidates.stream().map(item -> item.optString("title")).toArray(String[]::new);
            new AlertDialog.Builder(this).setTitle("Which deadline moved?")
                .setItems(names, (d, which) -> reviewDeadlineChange(change, candidates.get(which)))
                .setNegativeButton("Cancel", null).show();
        } else {
            new AlertDialog.Builder(this).setMessage("Save the opportunity before changing its deadline.")
                .setPositiveButton("Close", null).show();
        }
    }

    private void reviewDeadlineChange(AssistantCommand.DeadlineChange change, JSONObject item) {
        var kinds = new Deadlines.Kind[]{Deadlines.Kind.REGISTRATION, Deadlines.Kind.SUBMISSION};
        new AlertDialog.Builder(this).setTitle(item.optString("title") + " · " + change.date())
            .setItems(new String[]{"Change registration deadline", "Change submission deadline"}, (d, which) -> {
                var kind = kinds[which];
                var previous = Deadlines.get(item, kind);
                var zone = previous == null ? ZoneId.systemDefault() : previous.zone();
                var suggested = new Deadlines.Date(kind, change.date(), null, zone);
                editDate(kind, suggested, updated -> {
                    if (updated == null) return;
                    Deadlines.set(item, kind, updated);
                    put(item, "sourceChecked", false);
                    item.remove("prepPlan");
                    DeskData.touch(item);
                    save("opportunities", opportunities);
                    render();
                    showDeadlineRescue(item);
                });
            }).setNegativeButton("Cancel", null).show();
    }

    private void clearCapture() {
        getPreferences(MODE_PRIVATE).edit().remove("inboxType").remove("inboxTitle").remove("inboxLink").apply();
    }

    private void showVoiceSetup() {
        var form = dialogBody();
        var prefs = getPreferences(MODE_PRIVATE);
        var name = field(form, "What should I call you?", prefs.getString("preferredName", ""));
        name.setSingleLine(true);
        String[] languages = {"Phone default", "English (India)", "English (US)", "English (UK)", "हिन्दी (भारत)"};
        String[] tags = {"", "en-IN", "en-US", "en-GB", "hi-IN"};
        var language = select(form, "Speech language", languages, index(tags, prefs.getString("speechLanguage", "")));
        var useHindiSpeech = new android.widget.CheckBox(this);
        useHindiSpeech.setText("Use Hindi phone speech without owner voice matching");
        useHindiSpeech.setChecked("hi-IN".equals(prefs.getString("speechLanguage", "")));
        useHindiSpeech.setVisibility("hi-IN".equals(prefs.getString("speechLanguage", "")) ? View.VISIBLE : View.GONE);
        form.addView(useHindiSpeech);
        language.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(android.widget.AdapterView<?> parent, View view, int position, long id) {
                useHindiSpeech.setVisibility("hi-IN".equals(tags[position]) ? View.VISIBLE : View.GONE);
            }
            @Override public void onNothingSelected(android.widget.AdapterView<?> parent) {}
        });
        var words = field(form, "Names or phrases to recognize, separated by commas", prefs.getString("speechVocabulary", ""));
        var auto = new android.widget.CheckBox(this);
        auto.setText(R.string.voice_auto_start);
        auto.setChecked(prefs.getBoolean("speechAutoStart", false));
        form.addView(auto);
        addText(form, ownerVoice.enrolled() ? "Owner voice matching is available in English. The profile stays saved when you switch to Hindi."
            : "Enroll your voice for English commands or test how Android hears a phrase.", 15, MUTED, false);
        var dialog = formDialog("Voice setup", form);
        java.util.function.BooleanSupplier save = () -> {
            if (value(name).length() > 60) {
                name.setError("Use up to 60 characters.");
                return false;
            }
            if (value(words).length() > 400) {
                words.setError("Use up to 400 characters.");
                return false;
            }
            String selected = tags[language.getSelectedItemPosition()];
            if ("hi-IN".equals(selected) && !useHindiSpeech.isChecked()) {
                Toast.makeText(this, "Confirm Hindi phone speech to use Hindi on this phone.", Toast.LENGTH_LONG).show();
                return false;
            }
            prefs.edit().putString("preferredName", value(name)).putString("speechLanguage", selected)
                .putString("speechVocabulary", value(words)).putBoolean("speechAutoStart", auto.isChecked()).apply();
            return true;
        };
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> { if (save.getAsBoolean()) dialog.dismiss(); });
        addButton(form, "Test my voice", true, () -> {
            if (!save.getAsBoolean()) return;
            dialog.dismiss();
            showAssistant("", false, true);
        });
        addButton(form, ownerVoice.enrolled() ? "Re-enroll my voice" : "Enroll my voice", false, () -> {
            if (!save.getAsBoolean()) return;
            dialog.dismiss();
            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                showVoiceEnrollment();
            } else {
                microphonePermission = granted -> {
                    if (granted) showVoiceEnrollment();
                    else Toast.makeText(this, "Allow microphone access to enroll your voice.", Toast.LENGTH_LONG).show();
                };
                requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, 3);
            }
        });
        if (ownerVoice.enrolled()) addButton(form, "Remove voice profile", false, () -> confirmDelete("voice profile", () -> {
            prefs.edit().remove(OwnerVoice.PROFILE).apply();
            dialog.dismiss();
            showVoiceSetup();
        }));
    }

    private boolean checksOwnerVoice() {
        return ownerVoice.enrolled() && !"hi-IN".equals(getPreferences(MODE_PRIVATE).getString("speechLanguage", ""));
    }

    private void showVoiceEnrollment() {
        var content = dialogBody();
        addText(content, "Record three sentences in your normal voice. Your voice profile stays on this phone. Voice matching can make mistakes or accept a recording.", 16, INK, false);
        String[] phrases = {"Help me plan my week and make time for my project.",
            "Remind me to finish my portfolio before Friday evening.",
            "Show me my schedule and suggest a good time to focus."};
        var prompt = addText(content, phrases[0], 16, ACCENT, true);
        var status = addText(content, getString(R.string.voice_sample_count, 1, phrases.length), 15, MUTED, false);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        var record = button("Record sample", true, () -> {});
        addAction(content, record);
        var samples = new ArrayList<float[]>();
        var dialog = new AlertDialog.Builder(this).setTitle("Enroll my voice").setView(scroll(content))
            .setNegativeButton("Cancel", null).create();
        enrollmentDialog = dialog;
        dialog.setOnDismissListener(ignored -> {
            enrollmentDialog = null;
            ownerVoice.cancel();
        });
        record.setOnClickListener(view -> {
            record.setEnabled(false);
            status.setText(R.string.voice_sample_recording);
            ownerVoice.enrollSample(sample -> {
                record.setEnabled(true);
                if (!ownerVoice.consistent(samples, sample)) {
                    status.setText(R.string.voice_sample_mismatch);
                    return;
                }
                samples.add(sample);
                if (samples.size() < phrases.length) {
                    prompt.setText(phrases[samples.size()]);
                    status.setText(getString(R.string.voice_sample_count, samples.size() + 1, phrases.length));
                    return;
                }
                try {
                    ownerVoice.save(samples);
                    dialog.dismiss();
                    Toast.makeText(this, "Owner voice enrolled.", Toast.LENGTH_SHORT).show();
                    showVoiceSetup();
                } catch (JSONException error) {
                    samples.remove(samples.size() - 1);
                    status.setText(R.string.voice_profile_save_failed);
                }
            }, error -> {
                record.setEnabled(true);
                status.setText(error);
            });
        });
        dialog.show();
    }

    private void showAssistant(String prompt, boolean answerNow) {
        showAssistant(prompt, answerNow, false);
    }

    private void showAssistant(String prompt, boolean answerNow, boolean microphoneTest) {
        LinearLayout content = dialogBody();
        LinearLayout voicePanel = card(content, STUDIO);
        voicePanel.setBackground(assistantSurface());
        var voiceHeader = new LinearLayout(this);
        voiceHeader.setGravity(Gravity.CENTER_VERTICAL);
        voicePanel.addView(voiceHeader);
        var voiceCopy = column();
        voiceHeader.addView(voiceCopy, new LinearLayout.LayoutParams(0, -2, 1));
        TextView status = addText(voiceCopy, microphoneTest ? "Try saying “Hey Juno, open my notes.”" :
            "Tap Speak, then ask a question.", 15, CORE_LIGHT, true);
        var core = addAssistantCore(voiceHeader);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        LinearLayout voiceActions = microphoneTest ? voicePanel : actionRow(voicePanel, roomForCompactColumns());
        Button speak = button(getString(R.string.speak), true, () -> {});
        speak.setTextColor(STUDIO);
        speak.setBackground(pressable(CORE_LIGHT, 13, 0));
        speak.setCompoundDrawablesWithIntrinsicBounds(icon(DeskIcon.Glyph.MIC, 18, STUDIO), null, null, null);
        speak.setCompoundDrawablePadding(dp(7));
        addAction(voiceActions, speak);
        Button handsFree = button("Start hands-free", false, () -> {});
        handsFree.setTextColor(Color.WHITE);
        handsFree.setBackground(pressable(0x18ffffff, 13, 0x62ffffff));
        handsFree.setPadding(dp(5), dp(8), dp(5), dp(8));
        if (!microphoneTest) addAction(voiceActions, handsFree);
        LinearLayout composer = card(content, Color.WHITE);
        EditText question = field(composer, "Ask about your plan", prompt);
        question.setHint(R.string.assistant_hint);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(microphoneTest ? "Microphone test" : "Juno").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        LinearLayout answer = card(content, Color.WHITE);
        answer.setVisibility(View.GONE);
        Button fallback = button("Use phone speech screen", false, () -> {});
        fallback.setVisibility(View.GONE);
        var speech = new AssistantSpeech(dialog, question, status, speak, fallback, answer, handsFree, microphoneTest, core);
        if (!microphoneTest) {
            addButton(composer, "Ask", false, () -> {
                if (required(question)) speech.handle(value(question), false);
            });
            speech.chatButton = button("Start chat", false, () -> speech.setChat(!speech.chat, false));
            addAction(actionRow(composer, false), speech.chatButton);
            var prompts = actionRow(composer, roomForCompactColumns());
            for (String phrase : new String[]{"Plan my day", "Plan my week"}) {
                var suggestion = button(phrase, false, () -> speech.handle(phrase, false));
                suggestion.setTextSize(13);
                suggestion.setPadding(dp(5), dp(8), dp(5), dp(8));
                addAction(prompts, suggestion);
            }
        }
        content.addView(fallback);
        speak.setOnClickListener(view -> speech.listen());
        fallback.setOnClickListener(view -> speech.openPhoneSpeech());
        handsFree.setOnClickListener(view -> speech.toggleHandsFree());
        if (!microphoneTest) addButton(content, "Research setup", false, () -> {
            speech.stopHandsFree("Voice paused for research setup.");
            showResearchSetup();
        });
        if (!microphoneTest) addButton(content, "Gemini setup", false, () -> {
            speech.stopHandsFree("Voice paused for Gemini setup.");
            showGeminiSetup();
        });
        dialog.show();
        dialog.getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN);
        interruptSpeech = () -> {
            if (speech.handsFree || microphone.isListening() || ownerVoice.busy()) speech.stopHandsFree("Listening paused. Tap Speak to try again.");
        };
        dialog.setOnDismissListener(d -> {
            speech.stopHandsFree("");
            interruptSpeech = null;
            microphonePermission = null;
            phoneSpeechResult = null;
        });
        if (answerNow && microphoneTest) speech.result(prompt);
        else if (answerNow) speech.handle(prompt, true);
        else if (microphoneTest) speech.listen();
        else if (prompt.isEmpty() && getPreferences(MODE_PRIVATE).getBoolean("speechAutoStart", false)) speech.toggleHandsFree();
    }

    private final class AssistantSpeech implements VoiceInput.Listener {
        private boolean chat;
        private Button chatButton;
        private final ArrayList<GeminiAdvice.Exchange> conversation = new ArrayList<>();
        final AlertDialog dialog;
        final EditText question;
        final TextView status;
        final Button speak;
        final Button fallback;
        final LinearLayout answer;
        final Button handsFreeButton;
        final boolean microphoneTest;
        final AssistantCoreView core;
        final Runnable listenAgain = this::listen;
        boolean useSystem;
        boolean handsFree;
        boolean researching;
        boolean capturingPlan;
        String lastText = "";
        String lastWeb = "";
        String lastWebQuestion = "";
        ResearchClient.Answer lastResearch;
        FocusDraft lastFocus;
        FocusDraft pendingFocus;
        Runnable pendingFocusStart;
        long focusStartUntil;
        LocalDate protectedDate;
        boolean protect;
        String captureLink = getPreferences(MODE_PRIVATE).getString("inboxLink", "");

        AssistantSpeech(AlertDialog dialog, EditText question, TextView status, Button speak,
                        Button fallback, LinearLayout answer, Button handsFreeButton, boolean microphoneTest, AssistantCoreView core) {
            this.dialog = dialog;
            this.question = question;
            this.status = status;
            this.speak = speak;
            this.fallback = fallback;
            this.answer = answer;
            this.handsFreeButton = handsFreeButton;
            this.microphoneTest = microphoneTest;
            this.core = core;
        }

        void reset(String message) {
            core.setPhase(AssistantCoreView.Phase.IDLE);
            status.removeCallbacks(listenAgain);
            microphone.cancel();
            ownerVoice.cancel();
            voice.stop();
            speak.setEnabled(true);
            speak.setText(R.string.speak);
            status.setText(message);
        }

        void toggleHandsFree() {
            if (handsFree) {
                stopHandsFree("Hands-free stopped.");
                return;
            }
            handsFree = true;
            handsFreeButton.setText(R.string.stop_hands_free);
            listen();
        }

        void stopHandsFree(String message) {
            handsFree = false;
            capturingPlan = false;
            handsFreeButton.setText(R.string.start_hands_free);
            reset(message);
        }

        void nextTurn() {
            if (!handsFree || !dialog.isShowing() || researching) return;
            status("Hands-free is active. Listening again shortly…");
            status.postDelayed(listenAgain, 550);
        }

        void listen() {
            if (researching) return;
            status.removeCallbacks(listenAgain);
            if (checksOwnerVoice() && !microphoneTest) {
                if (ownerVoice.busy()) {
                    ownerVoice.finish();
                    speak.setEnabled(false);
                    status("Checking your voice…");
                } else requestMicrophone(true);
                return;
            }
            if (microphone.isListening()) {
                status("Recognizing your question…");
                speak.setEnabled(false);
                microphone.finish();
                return;
            }
            voice.stop();
            if (!useSystem && microphone.hasLocalRecognizer()) {
                requestMicrophone(true);
            } else if (microphone.hasSystemRecognizer()) {
                consentToPhoneSpeech(() -> requestMicrophone(false), () -> stopHandsFree("Voice session stopped."));
            } else {
                openPhoneSpeech();
            }
        }

        void requestMicrophone(boolean local) {
            if (!dialog.isShowing()) return;
            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                speak.setText(R.string.finish_speaking);
                if (checksOwnerVoice() && !microphoneTest) {
                    voice.stop();
                    fallback.setVisibility(View.GONE);
                    status("Listening on this phone… speak now.");
                    ownerVoice.recognize(this::result, this::failed);
                } else microphone.start(local, this);
            } else if (getPreferences(MODE_PRIVATE).getBoolean("micPermissionAsked", false)
                && !shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO)) {
                failed("Microphone access is off. Allow it in Android Settings → Apps → Juno → Permissions, or use the phone speech screen.");
            } else {
                status("Allow microphone access to speak here.");
                getPreferences(MODE_PRIVATE).edit().putBoolean("micPermissionAsked", true).apply();
                microphonePermission = granted -> {
                    if (!dialog.isShowing()) return;
                    if (granted) requestMicrophone(local);
                    else failed("Microphone access was declined. Enable it in Settings or use the phone speech screen.");
                };
                requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, 3);
            }
        }

        void openPhoneSpeech() {
            if (checksOwnerVoice() && !microphoneTest) {
                failed("Use Speak for owner voice, or type a command.");
                return;
            }
            if (handsFree) stopHandsFree("Hands-free requires an in-app speech recognizer. You can speak one question at a time.");
            Intent intent = microphone.request(false)
                .putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, getString(R.string.assistant_hint));
            if (intent.resolveActivity(getPackageManager()) == null) {
                failed("No speech screen is installed. Enable a speech recognition service or use your keyboard’s microphone.");
                return;
            }
            consentToPhoneSpeech(() -> {
                if (!dialog.isShowing()) return;
                try {
                    status("Listening through your phone’s speech screen…");
                    phoneSpeechResult = this::result;
                    phoneSpeechTest = microphoneTest;
                    startActivityForResult(intent, 13);
                } catch (android.content.ActivityNotFoundException | SecurityException error) {
                    phoneSpeechResult = null;
                    phoneSpeechTest = false;
                    failed("Couldn’t open phone speech. Use your keyboard’s microphone or type your question.");
                }
            }, () -> stopHandsFree("Voice session stopped."));
        }

        @Override public void status(String message) {
            status.setText(message);
            if (message.startsWith("Listening") || message.startsWith("Starting microphone")) {
                core.setPhase(AssistantCoreView.Phase.LISTENING);
            } else if (message.startsWith("Recognizing") || message.startsWith("Checking")
                    || message.startsWith("Asking Gemini") || message.startsWith("Searching")) {
                core.setPhase(AssistantCoreView.Phase.THINKING);
            }
        }

        @Override public void result(String words) {
            if (!dialog.isShowing()) return;
            if (words.isEmpty()) {
                failed("No words came through. Tap Speak to try again.");
                return;
            }
            question.setText(words);
            if (microphoneTest) {
                reset("Test complete. Check the words shown below.");
                return;
            }
            handle(words, true);
        }

        @Override public void failed(String message) {
            if (!dialog.isShowing()) return;
            stopHandsFree(message);
            fallback.setVisibility(checksOwnerVoice() && !microphoneTest ? View.GONE : View.VISIBLE);
            if (microphone.hasLocalRecognizer() && microphone.hasSystemRecognizer()
                && message.startsWith("English speech")) useSystem = true;
        }

        void handle(String words, boolean spoken) {
            if (researching) return;
            String prompt = AssistantCommand.withoutGreeting(words);
            String cloudQuestion = GeminiAdvice.question(prompt);
            if (cloudQuestion != null) {
                askGemini(cloudQuestion, spoken);
                return;
            }
            String casual = CasualHindi.command(prompt);
            reset(spoken ? "Question recognized." : "");
            if (prompt.isEmpty()) {
                respond("What would you like me to do?", spoken, null);
                return;
            }
            if (casual.equals("stop listening") || prompt.trim().toLowerCase(java.util.Locale.ROOT).replaceFirst("[.!?]+$", "")
                .matches("stop hands[ -]free|stop listening|end voice session")) {
                stopHandsFree("Hands-free stopped.");
                respond(casual.isEmpty() ? "I’ve stopped listening." : "ठीक है, माइक बंद कर दिया।", spoken, null);
                return;
            }
            if (prompt.length() > 6000) {
                failed("Please shorten this request.");
                return;
            }
            if (!capturingPlan) {
                if (awayVoice(AssistantCommand.normalized(prompt), spoken)) return;
                var filing = VoiceNotes.filing(prompt);
                if (filing != null) {
                    VoiceNotes.save(MainActivity.this, null, filing.text(), filing.folder());
                    syncSavedVoiceNotes();
                    turn(new AssistantReply("Saved in " + filing.folder().replace("/", " / ") + ".", "Open folder",
                        () -> showAssistantNotes("", filing.folder())), spoken);
                    return;
                }
                String folder = VoiceNotes.requestedFolder(prompt);
                if (folder != null) {
                    turn(new AssistantReply("Ready to open " + folder.replace("/", " / ") + ".", "Open folder",
                        () -> showAssistantNotes("", folder)), spoken);
                    return;
                }
                String phrase = AssistantCommand.normalized(prompt);
                if (phrase.matches("let['’]?s chat|baat karte hain|बात करते हैं|end chat|stop chatting")) {
                    boolean hindiChat = phrase.startsWith("baat") || phrase.startsWith("बात");
                    setChat(phrase.startsWith("let") || hindiChat, spoken, hindiChat);
                    return;
                }
            }
            boolean followingPlan = capturingPlan;
            capturingPlan = false;
            if (!followingPlan && Workload.command(prompt)) {
                pendingFocusStart = null;
                turn(new AssistantReply("Open your workload to review what fits and pick one task to focus on.",
                    "Open workload manager", MainActivity.this::showWorkload), spoken);
                return;
            }
            if (!followingPlan && WorkList.startPlan(prompt)) {
                capturingPlan = true;
                pendingFocusStart = null;
                turn(new AssistantReply(handsFree ? "Tell me your plan. I’ll show it for review."
                    : "Tap Speak and tell me your plan. I’ll show it for review.", null, null), spoken);
                return;
            }
            String planDraft = AssistantCommand.normalized(prompt).matches("cancel|never mind") ? ""
                : WorkList.planDraft(prompt, followingPlan);
            if (!planDraft.isEmpty()) {
                pendingFocusStart = null;
                turn(new AssistantReply("Review the plan draft. Saved tasks will appear in your workload.",
                    "Review plan draft", () -> showWorkList(planDraft, WorkList.hindi(prompt), false, true)), spoken);
                return;
            }
            String tasks = WorkList.draft(prompt);
            if (!tasks.isEmpty() || WorkList.show(prompt)) {
                pendingFocusStart = null;
                boolean hindi = WorkList.hindi(prompt) || prompt.toLowerCase(java.util.Locale.ROOT)
                    .matches("(?s).*(?:aaj mujhe|mere kaam|meri list|list (?:mein|me) daal do).*");
                String response = tasks.isEmpty() ? (hindi ? "ये रही आपकी काम की लिस्ट।" : "Your work list is ready to open.")
                    : (hindi ? "काम अलग कर दिए हैं। एक बार देख लो, फिर लिस्ट में सेव कर दो।" : "Review the tasks before adding them to your work list.");
                turn(new AssistantReply(response, tasks.isEmpty() ? "Open work list" : "Review tasks",
                    () -> showWorkList(tasks, hindi)), spoken);
                return;
            }
            if (casual.equals("confirm focus") || AssistantCommand.normalized(prompt).matches("confirm focus|start that focus session")) {
                Runnable action = pendingFocusStart;
                pendingFocusStart = null;
                if (action != null && android.os.SystemClock.elapsedRealtime() < focusStartUntil) {
                    dialog.dismiss();
                    action.run();
                } else turn(new AssistantReply(casual.isEmpty() ? "Say start focus to prepare a session first."
                    : "पहले बोलो, फोकस शुरू करो।", null, null), spoken);
                return;
            }
            pendingFocusStart = null;
            String noteQuery = AssistantCommand.noteQuery(prompt);
            if (noteQuery != null) {
                respond(AssistantCommand.hindiNote(prompt) ? "अपने नोट यहाँ देख लो।" : "Your voice notes are ready to open.",
                    spoken, () -> {
                        dialog.dismiss();
                        showAssistantNotes(noteQuery);
                    });
                return;
            }
            if (!casual.isEmpty()) {
                var now = ZonedDateTime.now();
                AssistantReply reply = switch (casual) {
                    case "plan my day" -> dailyReply(now, true);
                    case "plan my week" -> weeklyReply(now, true);
                    default -> suggestPrep(AssistantCommand.parse(casual), false, true);
                };
                if (casual.equals("plan my day") || casual.equals("plan my week")) {
                    lastFocus = firstFocus(casual.equals("plan my week"));
                }
                if (casual.equals("start focus") && "Start prep session".equals(reply.actionLabel())) {
                    pendingFocusStart = reply.action();
                    focusStartUntil = android.os.SystemClock.elapsedRealtime() + 60_000;
                }
                turn(reply, spoken);
                return;
            }
            var resume = AssistantCommand.resumeNote(prompt);
            String project = AssistantCommand.resumeProject(prompt);
            if (resume != null) {
                turn(resumeReply(findProject(resume.project()), true, resume.detail()), spoken);
                return;
            }
            if (!project.isEmpty() && !project.equalsIgnoreCase("listening")) {
                turn(resumeReply(findProject(project), false, ""), spoken);
                return;
            }
            if (planningTurn(prompt, spoken) || captureTurn(prompt, spoken)) return;
            boolean previous = AssistantCommand.savePrevious(prompt);
            String note = previous ? lastText : AssistantCommand.noteText(prompt);
            String goal = AssistantCommand.goalText(prompt);
            var preference = OpportunityAdvice.preference(note.isEmpty() ? prompt : note);
            if (!goal.isEmpty()) {
                var reply = new AssistantReply("Your goal draft is ready. Add a monthly milestone and a first action for this week.",
                    "Review goal plan", () -> goalForm(null, goal));
                lastText = reply.answer();
                showAssistantReply(answer, dialog, reply, false);
                announce(reply.answer(), spoken);
            } else if (!previous && preference != null) {
                AssistantReply reply = rememberPreference(preference);
                lastText = reply.answer();
                showAssistantReply(answer, dialog, reply, false);
                announce(reply.answer(), spoken);
            } else if (!note.isEmpty()) {
                saveAssistantNote(note);
                lastText = note;
                respond(AssistantCommand.hindiNote(prompt) ? "ठीक है, नोट सेव कर दिया।" : "Saved to Voice notes.",
                    spoken, this::openNotes);
            } else if (previous) {
                respond("There’s nothing to save yet. Say “Remember this” followed by a note.", spoken, null);
            } else if (AssistantCommand.research(prompt) || researchFollowUp(prompt)) {
                research(prompt, spoken);
            } else if (prompt.toLowerCase(java.util.Locale.ROOT).matches("(?s)^save (?:this|that) (?:hackathon|opportunity|internship|scholarship).*")) {
                var link = URL.matcher(prompt);
                if (link.find()) {
                    String address = link.group().replaceFirst("[).,;!?]+$", "");
                    showAssistantReply(answer, dialog, new AssistantReply("Review the opportunity details before saving.",
                        "Review opportunity", () -> opportunityForm(null, Uri.parse(address).getHost(), address)), false);
                    announce("I’ve prepared an opportunity draft for you to review.", spoken);
                } else if (lastResearch != null) {
                    showAssistantReply(answer, dialog, new AssistantReply("Choose the organizer’s page for the opportunity draft.",
                        "Choose a source", () -> chooseResearchSource(lastResearch)), false);
                    announce("Choose the organizer’s page for the opportunity draft.", spoken);
                } else {
                    respond("Share or paste the opportunity link, or ask me to research it first.", spoken, null);
                }
            } else {
                var command = AssistantCommand.parse(prompt);
                if (command.kind() == AssistantCommand.Kind.HELP && chat) {
                    askGemini(prompt, spoken, true);
                } else if (command.kind() == AssistantCommand.Kind.HELP && GeminiAdvice.brainstorming(prompt)) {
                    askGemini(prompt, spoken);
                } else if (command.kind() == AssistantCommand.Kind.HELP) {
                    lastText = prompt;
                    respond("I can save that as a note or look it up with web research.", spoken, null);
                    addButton(answer, "Research this on the web", true, () -> research(prompt, spoken));
                    addButton(answer, "Save as a note", false, () -> {
                        saveAssistantNote(prompt);
                        respond("Saved to Voice notes.", spoken, this::openNotes);
                    });
                } else {
                    if (command.kind() == AssistantCommand.Kind.TODAY || command.kind() == AssistantCommand.Kind.WEEK) {
                        lastFocus = firstFocus(command.kind() == AssistantCommand.Kind.WEEK);
                    }
                    if (command.kind() == AssistantCommand.Kind.CONFLICTS) {
                        var conflicts = calendarConflicts(ZonedDateTime.now());
                        if (!conflicts.isEmpty()) {
                            var row = conflicts.get(0);
                            lastFocus = new FocusDraft(focusRequest(row), Instant.ofEpochMilli(row.optLong("start"))
                                .atZone(ZoneId.systemDefault()), row.optString("id"));
                        }
                    }
                    AssistantReply reply = assistantReply(prompt);
                    if (command.kind() == AssistantCommand.Kind.FOCUS && "Start prep session".equals(reply.actionLabel())) {
                        pendingFocusStart = reply.action();
                        focusStartUntil = android.os.SystemClock.elapsedRealtime() + 60_000;
                        reply = new AssistantReply(reply.answer() + " Say confirm focus to start the timer.",
                            reply.actionLabel(), reply.action());
                    }
                    lastText = reply.answer();
                    showAssistantReply(answer, dialog, reply, false);
                    announce(reply.answer(), spoken);
                }
            }
        }

        private void turn(AssistantReply reply, boolean spoken) {
            lastText = reply.answer();
            showAssistantReply(answer, dialog, reply, false);
            announce(reply.answer(), spoken);
        }

        private boolean captureTurn(String prompt, boolean spoken) {
            var capture = AssistantCommand.capture(prompt);
            var link = URL.matcher(prompt);
            if (capture != null) {
                captureLink = link.find() ? link.group().replaceFirst("[).,;!?]+$", "") : "";
                if (!captureLink.isEmpty()) capture = new AssistantCommand.Capture(capture.type(), capture.detail().replace(captureLink, "").trim());
                getPreferences(MODE_PRIVATE).edit().putString("inboxType", capture.type()).putString("inboxTitle", capture.detail())
                    .putString("inboxLink", captureLink).apply();
                showCapture(capture, spoken);
            } else if (pendingCapture() != null && AssistantCommand.normalized(prompt).matches("(?:show|open) my opportunity draft")) {
                showCapture(pendingCapture(), spoken);
            } else if (pendingCapture() != null && AssistantCommand.normalized(prompt).matches("cancel (?:capture|opportunity draft)")) {
                clearCapture();
                captureLink = "";
                turn(new AssistantReply("Opportunity capture cancelled.", null, null), spoken);
            } else if (pendingCapture() != null && (prompt.startsWith("https://") || prompt.startsWith("http://")
                || AssistantCommand.normalized(prompt).startsWith("here's the link")) && link.find()) {
                captureLink = link.group().replaceFirst("[).,;!?]+$", "");
                getPreferences(MODE_PRIVATE).edit().putString("inboxLink", captureLink).apply();
                showCapture(pendingCapture(), spoken);
            } else return false;
            return true;
        }

        private void showCapture(AssistantCommand.Capture capture, boolean spoken) {
            String link = captureLink;
            turn(new AssistantReply(link.isEmpty() ? "I started an opportunity draft. Paste the link here or share it from your browser."
                : "The draft is ready to review. First, check the organizer’s rules and deadline.",
                "Review opportunity draft", () -> opportunityDraft(capture, link, null)), spoken);
            if (!link.isEmpty()) addButton(answer, "Research deadline and prep", false,
                () -> research("Research this " + capture.type() + " at " + link + ". Verify the official cutoff and suggest the first prep step.", false));
        }

        private boolean awayVoice(String text, boolean spoken) {
            var match = java.util.regex.Pattern.compile(
                "(?:please |can you )?(scroll up|scroll down|next tab|previous tab|open calculator|open notes|open calendar|open reminders) on (?:my |the )?(?:mac|macbook)").matcher(text);
            if (!match.matches() || !DeskData.prefs(MainActivity.this).contains("awayHost")) return false;
            String action = match.group(1);
            int generation = accountGeneration;
            long sent = System.currentTimeMillis();
            new Thread(() -> {
                String status;
                try {
                    var host = pairedHost();
                    if (generation != accountGeneration || !host.host().startsWith("100.")) return;
                    if (action.startsWith("open ")) {
                        host.scheduleMacJob(java.util.UUID.randomUUID().toString(), sent, action.substring(5));
                        status = "Queued on your Mac. Check Mac jobs for the result.";
                    } else {
                        status = host.navigate(action, sent) ? "Sent to the active Mac window."
                            : "Check Accessibility for Juno and the active window. Tab commands need a supported browser.";
                    }
                } catch (Exception e) {
                    status = "Couldn’t confirm that action. Check your Mac and Tailscale connection.";
                }
                String reply = status;
                runOnUiThread(() -> {
                    if (generation == accountGeneration && !isDestroyed() && dialog.isShowing())
                        turn(new AssistantReply(reply, null, null), spoken);
                });
            }, "juno-away-voice").start();
            return true;
        }

        private boolean planningTurn(String prompt, boolean spoken) {
            String text = AssistantCommand.normalized(prompt);
            if (text.matches("wake (?:up )?(?:my |the )?(?:mac|macbook)(?: up)?")) {
                dialog.dismiss();
                wakeMyMac();
                return true;
            }
            if (text.matches("schedule (?:a )?(?:mac plan brief|plan brief on (?:my |the )?mac)")) {
                dialog.dismiss();
                if (DeskData.prefs(MainActivity.this).contains("privateSyncToken")) scheduleMacJob(null);
                else handoffMessage("Pair with Juno before scheduling jobs on your Mac.");
                return true;
            }
            var appJob = java.util.regex.Pattern
                .compile("(?:can you )?open (calculator|calendar|notes|reminders) on (?:my |the )?(?:mac|macbook)")
                .matcher(text);
            if (appJob.matches()) {
                String app = appJob.group(1);
                String title = "Open " + Character.toUpperCase(app.charAt(0)) + app.substring(1);
                turn(new AssistantReply("I can send that to your Mac now or schedule it.",
                    "Review Mac job", () -> confirmMacJob(title, app)), spoken);
                return true;
            }
            if (text.matches("(?:ask (?:my |the )?mac to (?:prepare|make) my plan|prepare my plan on (?:my |the )?mac)")) {
                turn(new AssistantReply("Asking your Mac for a plan brief…", null, null), false);
                requestMacPlanBrief(brief -> {
                    if (dialog.isShowing()) turn(new AssistantReply(brief, null, null), spoken);
                });
                return true;
            }
            var target = AssistantCommand.targetDraft(prompt);
            if (target != null) {
                var period = Progress.period(LocalDate.now(), ZoneId.systemDefault(), target.weekly());
                turn(new AssistantReply("Review your " + target.minutes() + "-minute " + (target.weekly() ? "weekly" : "daily")
                    + " focus target.", "Review target", () -> editTarget(period, target.minutes(), MainActivity.this::showTargets)), spoken);
                return true;
            }
            var deadline = AssistantCommand.deadlineChange(prompt, LocalDate.now());
            if (deadline != null) {
                String itemId = lastFocus == null ? "" : lastFocus.request().id();
                pendingFocus = null;
                lastFocus = null;
                protectedDate = null;
                turn(new AssistantReply("Review the new date, " + deadline.date() + ". Then I’ll check which prep still fits.",
                    "Review deadline change", () -> reviewDeadlineChange(deadline, itemId)), spoken);
                return true;
            }
            if (text.matches("confirm (?:the )?(?:change|move|block|protection)")) {
                var proposal = pendingFocus;
                if (proposal != null) {
                    pendingFocus = null;
                    String id = trackFocus(proposal);
                    if (!id.isEmpty()) {
                        lastFocus = new FocusDraft(proposal.request(), proposal.start(), id);
                        turn(new AssistantReply("Saved in your focus plan.", "View tracked blocks", MainActivity.this::showFocusBlocks), spoken);
                    } else turn(new AssistantReply("The time is no longer available. Ask me for another slot.", null, null), spoken);
                    return true;
                }
                if (protectedDate != null) {
                    var date = protectedDate;
                    protectedDate = null;
                    saveProtection(date, protect);
                    turn(new AssistantReply(protect ? "I’ll keep " + date + " free in future suggestions."
                        : "I can suggest blocks on " + date + " again.", null, null), spoken);
                    return true;
                }
                turn(new AssistantReply("There’s no change waiting for confirmation.", null, null), spoken);
                return true;
            }
            if (text.matches("cancel (?:the )?(?:change|move|block|protection)")) {
                pendingFocus = null;
                protectedDate = null;
                turn(new AssistantReply("Change cancelled.", null, null), spoken);
                return true;
            }
            var day = AssistantCommand.protectedDay(text, LocalDate.now());
            if (day != null) {
                pendingFocus = null;
                protectedDate = day;
                protect = text.startsWith("protect ");
                boolean action = protect;
                turn(new AssistantReply((action ? "Keep " : "Free up ") + day + (action
                    ? " clear of future suggestions? Existing blocks stay booked. Say confirm change."
                    : " for future suggestions? Say confirm change."), "Review change",
                    () -> new AlertDialog.Builder(MainActivity.this).setTitle("Change protected day?")
                        .setMessage(day.toString()).setPositiveButton("Save", (d, which) -> saveProtection(day, action))
                        .setNegativeButton("Cancel", null).show()), spoken);
                return true;
            }
            var move = Pattern.compile("^(?:move|reschedule) (?:that|it|my (?:focus )?block) to (.+)$").matcher(text);
            LocalDate moveDate = move.matches() ? AssistantCommand.protectedDay("protect " + move.group(1), LocalDate.now()) : null;
            var command = AssistantCommand.parse(prompt);
            boolean lighter = lastFocus != null && (text.matches("i(?:'m| am) (?:too tired|exhausted)(?: for (?:that|it))?|make (?:it|that) shorter")
                || command.minutes() > 0 && text.matches("i (?:only )?have .+"));
            if (moveDate == null && !lighter && !text.equals("track that")) return false;
            protectedDate = null;
            pendingFocus = null;
            var focusContext = lastFocus;
            if (focusContext == null && moveDate != null) focusContext = nextTrackedFocus();
            if (focusContext == null) {
                turn(new AssistantReply("Ask me to plan your day first, or choose a tracked block to move.", "Open today’s plan", MainActivity.this::showDailyPlan), spoken);
                return true;
            }
            var request = focusContext.request();
            if (lighter) {
                int minutes = command.minutes() == 0 ? Math.min(15, request.step().minutes()) : command.minutes();
                var step = Planner.fit(request.step(), minutes, command.energy() == 0 ? 3 : command.energy());
                request = new Planner.Request(request.id(), request.title(), step, request.cutoff());
            }
            boolean evening = lighter && (text.contains("tonight") || text.contains("this evening"));
            LocalDate date = moveDate != null ? moveDate : evening ? LocalDate.now() : focusContext.start().toLocalDate();
            var draft = suggestFocus(request, date, focusContext.existingId(), evening ? LocalTime.of(17, 0) : LocalTime.MIDNIGHT);
            if (draft == null) {
                turn(new AssistantReply("I couldn’t find an open block on " + date + " within your hours and cutoff.",
                    "Open today’s plan", MainActivity.this::showDailyPlan), spoken);
            } else {
                pendingFocus = draft;
                lastFocus = draft;
                turn(new AssistantReply(focusLabel(draft) + "\nSay confirm change to save this block.",
                    "Review proposed block", () -> showFocusDraft(draft, MainActivity.this::showFocusBlocks)), spoken);
            }
            return true;
        }

        boolean researchFollowUp(String prompt) {
            String lower = prompt.toLowerCase(java.util.Locale.ROOT);
            return (!lastWeb.isEmpty() && (lower.startsWith("what about ") || lower.startsWith("can you verify "))) ||
                (lower.matches("(?s)^save (?:this|that) (?:hackathon|opportunity|internship|scholarship).*")
                    && (lower.contains("verify") || lower.contains("eligible") || lower.contains("research")));
        }

        void openNotes() {
            dialog.dismiss();
            showAssistantNotes();
        }

        void respond(String message, boolean spoken, Runnable action) {
            showAssistantReply(answer, dialog, new AssistantReply(message, "Open voice notes", action), false);
            announce(message, spoken);
        }

        void announce(String message, boolean spoken) {
            if (spoken || handsFree) {
                core.setPhase(AssistantCoreView.Phase.SPEAKING);
                voice.speak(message, () -> {
                    core.setPhase(AssistantCoreView.Phase.IDLE);
                    nextTurn();
                });
            }
        }

        void setChat(boolean enabled, boolean spoken) { setChat(enabled, spoken, false); }

        void setChat(boolean enabled, boolean spoken, boolean hindi) {
            if (researching) return;
            chat = enabled;
            conversation.clear();
            chatButton.setText(chat ? "End chat" : "Start chat");
            turn(new AssistantReply(chat
                ? (hindi ? "हाँ, बोलो। चैट के मैसेज जेमिनी को जाते हैं। तुम्हारे सेव किए हुए प्लान और नोट्स यहीं रहते हैं।"
                         : "Chat messages go to Gemini. Saved plans and notes stay in Juno.")
                : "Chat ended. You can still ask me about your plans.", null, null), spoken);
        }

        void askGemini(String prompt, boolean spoken) {
            askGemini(prompt, spoken, false);
        }

        void askGemini(String prompt, boolean spoken, boolean inChat) {
            if (researching) return;
            reset("Preparing Gemini question…");
            if (prompt.isEmpty() || prompt.length() > 2_000) {
                turn(new AssistantReply("Say “Ask Gemini” followed by a question of up to 2,000 characters.",
                    null, null), spoken);
                return;
            }
            String key;
            try {
                key = ResearchClient.loadSecret(MainActivity.this, GeminiAdvice.SECRET);
            } catch (Exception error) {
                key = "";
            }
            if (key.isEmpty()) {
                stopHandsFree("Gemini is optional.");
                turn(new AssistantReply("Add your own Gemini API key to ask Gemini for advice.",
                    "Open Gemini setup", MainActivity.this::showGeminiSetup), spoken);
                return;
            }
            String apiKey = key;
            var history = inChat ? java.util.List.copyOf(conversation) : java.util.List.<GeminiAdvice.Exchange>of();
            researching = true;
            speak.setEnabled(false);
            status("Asking Gemini…");
            new Thread(() -> {
                String response = null;
                try {
                    response = GeminiAdvice.answer(prompt, apiKey, history);
                } catch (Exception ignored) {}
                String reply = response;
                runOnUiThread(() -> {
                    researching = false;
                    if (!dialog.isShowing() || isDestroyed()) return;
                    reset("Gemini request finished.");
                    if (inChat && reply != null) {
                        conversation.add(new GeminiAdvice.Exchange(prompt, reply));
                        if (conversation.size() > 4) conversation.remove(0);
                    }
                    turn(new AssistantReply(reply != null ? reply
                        : "Gemini is unavailable. Check your internet connection and Gemini key, then try again.",
                        null, null), spoken);
                });
            }, "desk-gemini").start();
        }

        private void searchWithGemini(String prompt, boolean spoken, String key) {
            researching = true;
            speak.setEnabled(false);
            status("Searching the web and checking sources…");
            new Thread(() -> {
                GeminiAdvice.SearchResult result = null;
                try {
                    result = GeminiAdvice.search(prompt, key);
                } catch (Exception ignored) {
                    // Do not send the question to a second provider automatically.
                }
                var found = result;
                runOnUiThread(() -> {
                    researching = false;
                    if (!dialog.isShowing() || isDestroyed()) return;
                    reset(found == null ? "Search unavailable." : "Web research complete.");
                    lastResearch = null;
                    lastText = "";
                    lastWebQuestion = "";
                    lastWeb = "";
                    if (found == null) {
                        turn(new AssistantReply("I couldn’t get a sourced answer. You can open the search in your browser.",
                            "Open browser search", () -> browserResearch(prompt)), spoken);
                        return;
                    }
                    answer.removeAllViews();
                    answer.setVisibility(View.VISIBLE);
                    addText(answer, found.answer(), 16, INK, false);
                    for (var source : found.sources()) {
                        addButton(answer, source.title(), false, () ->
                            launch(new Intent(Intent.ACTION_VIEW, Uri.parse(source.url()))));
                    }
                    if (!found.suggestions().isEmpty()) {
                        var widget = new android.webkit.WebView(MainActivity.this);
                        widget.getSettings().setAllowFileAccess(false);
                        widget.getSettings().setAllowContentAccess(false);
                        widget.getSettings().setBlockNetworkLoads(true);
                        widget.setWebViewClient(new android.webkit.WebViewClient() {
                            @Override public boolean shouldOverrideUrlLoading(android.webkit.WebView view,
                                    android.webkit.WebResourceRequest request) {
                                if (request.hasGesture() && "https".equals(request.getUrl().getScheme())) {
                                    launch(new Intent(Intent.ACTION_VIEW, request.getUrl()));
                                }
                                return true;
                            }
                        });
                        answer.addView(widget, new LinearLayout.LayoutParams(-1, dp(90)));
                        String policy = "<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:\">";
                        widget.loadDataWithBaseURL(null, policy + found.suggestions(), "text/html", "UTF-8", null);
                    }
                    announce(found.answer(), spoken);
                });
            }, "desk-gemini-search").start();
        }

        private void browserResearch(String prompt) {
            var address = Uri.parse("https://duckduckgo.com/").buildUpon().appendQueryParameter("q", prompt).build();
            launch(new Intent(Intent.ACTION_VIEW, address));
        }

        void research(String prompt, boolean spoken) {
            if (researching) return;
            reset("Preparing web research…");
            if (prompt.length() > 2000) {
                failed("Research questions can be up to 2,000 characters.");
                return;
            }
            String geminiKey = "";
            try {
                geminiKey = ResearchClient.loadSecret(MainActivity.this, GeminiAdvice.SECRET);
            } catch (Exception ignored) {
                // The existing research server remains available when Gemini is unconfigured.
            }
            if (!geminiKey.isEmpty()) {
                searchWithGemini(prompt, spoken, geminiKey);
                return;
            }
            ResearchClient.Config config;
            try {
                config = ResearchClient.load(MainActivity.this);
            } catch (Exception error) {
                config = null;
            }
            if (config == null) {
                stopHandsFree("Research is not connected.");
                showAssistantReply(answer, dialog, new AssistantReply(
                    "Connect Gemini in Settings for answers with sources, or open the search in your browser.",
                    "Open Gemini setup", MainActivity.this::showGeminiSetup), false);
                addButton(answer, "Open browser search", false, () -> browserResearch(prompt));
                return;
            }
            ResearchClient.Config connection = config;
            // Only prior web questions and answers are supplied as research context.
            String previous = lastWebQuestion.isEmpty() ? "" : lastWebQuestion + "\n" + lastWeb;
            String context = previous.substring(0, Math.min(previous.length(), 3000));
            researching = true;
            speak.setEnabled(false);
            answer.removeAllViews();
            answer.setVisibility(View.GONE);
            status("Searching the web and checking sources…");
            new Thread(() -> {
                try {
                    ResearchClient.Answer found = ResearchClient.search(connection, prompt, context);
                    runOnUiThread(() -> {
                        researching = false;
                        if (!dialog.isShowing() || isDestroyed()) return;
                        reset("Web research complete.");
                        lastWebQuestion = prompt;
                        lastWeb = found.plainText();
                        lastResearch = found;
                        lastText = notesFromResearch(found);
                        String fit = researchCalendarFit(found);
                        renderResearch(answer, dialog, found, prompt, fit);
                        var capture = pendingCapture();
                        if (capture != null && !captureLink.isEmpty() && prompt.startsWith("Research this " + capture.type() + " at " + captureLink + ".")) {
                            String link = captureLink;
                            addButton(answer, "Review opportunity draft with reported cutoff", true, () -> {
                                dialog.dismiss();
                                opportunityDraft(capture, link, found.cutoff());
                            });
                        }
                        announce(spokenResearch(found) + (fit.isEmpty() ? "" : " " + fit), spoken);
                    });
                } catch (Exception error) {
                    runOnUiThread(() -> {
                        researching = false;
                        if (!dialog.isShowing() || isDestroyed()) return;
                        failed("Research failed. " + (error instanceof java.io.IOException ? error.getMessage() :
                            "The research server returned an unreadable answer."));
                    });
                }
            }, "desk-research").start();
        }
    }

    private void saveAssistantNote(String text) {
        VoiceNotes.save(this, null, text);
        syncSavedVoiceNotes();
    }

    private void syncSavedVoiceNotes() {
        if (!VoiceNotes.folder(this).isEmpty()) VoiceNotes.refresh(this, success -> {
            if (!success) handoffMessage("Note saved on this phone. Sync will retry when you open Voice notes.");
        });
    }

    private void linkNotesFolder(String folder) {
        String previous = VoiceNotes.folder(this);
        if (previous.equals(folder)) return;
        VoiceNotes.link(this, folder);
        if (!previous.isEmpty() && !previous.equals(getPreferences(MODE_PRIVATE).getString("linkedPlan", ""))) {
            try {
                getContentResolver().releasePersistableUriPermission(Uri.parse(previous),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
            } catch (SecurityException ignored) {}
        }
    }

    private void showWorkList(String draft, boolean hindi) {
        showWorkList(draft, hindi, false);
    }

    private void pickScanLanguage() {
        if (scanningImage) return;
        new AlertDialog.Builder(this).setTitle("Scan image")
            .setItems(new String[]{"English", "हिन्दी"}, (dialog, choice) -> {
                var picker = new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("image/*")
                    .addCategory(Intent.CATEGORY_OPENABLE);
                try {
                    startActivityForResult(picker, choice == 0 ? SCAN_ENGLISH_IMAGE : SCAN_HINDI_IMAGE);
                } catch (android.content.ActivityNotFoundException error) {
                    Toast.makeText(this, "No image picker is available.", Toast.LENGTH_LONG).show();
                }
            }).setNegativeButton("Cancel", null).show();
    }

    private void scanImage(Uri image, boolean hindi) {
        if (scanningImage) return;
        scanningImage = true;
        Toast.makeText(this, "Reading text from the image…", Toast.LENGTH_SHORT).show();
        ImageScan.start(this, image, hindi, text -> runOnUiThread(() -> {
            scanningImage = false;
            if (isFinishing() || isDestroyed()) return;
            if (text.isEmpty()) {
                Toast.makeText(this, "No text found. Try a clearer image or the other language.", Toast.LENGTH_LONG).show();
            } else {
                showWorkList(text, hindi, true);
            }
        }), () -> runOnUiThread(() -> {
            scanningImage = false;
            if (!isFinishing() && !isDestroyed()) {
                Toast.makeText(this, "Couldn’t read that image. Try a screenshot or a clear photo.", Toast.LENGTH_LONG).show();
            }
        }));
    }

    private void showWorkList(String draft, boolean hindi, boolean scanned) {
        showWorkList(draft, hindi, scanned, false);
    }

    private void showWorkList(String draft, boolean hindi, boolean scanned, boolean plan) {
        var preferences = getPreferences(MODE_PRIVATE);
        var form = dialogBody();
        if (scanned) addText(form, "Keep the lines you want to add to your work list.", 15, MUTED, false);
        String saved = preferences.getString("workList", "");
        var input = field(form, hindi ? "हर पंक्ति में एक काम" : "One task per line", draft.isEmpty() ? saved : draft);
        input.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        input.setMinLines(4);
        var dialog = formDialog(plan ? "Review plan draft" : scanned ? "Review scanned text" : draft.isEmpty() ? "Work list" : "Review new tasks", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String edited = value(input);
            if (!draft.isEmpty() && edited.isEmpty()) return;
            String current = preferences.getString("workList", "");
            String next = draft.isEmpty() || current.isEmpty() ? edited : current + "\n" + edited;
            if (next.length() > 20_000) {
                input.setError("Keep your work list under 20,000 characters.");
                return;
            }
            preferences.edit().putString("workList", next).apply();
            dialog.dismiss();
            if (!draft.isEmpty()) {
                if (hindi) voice.speak("काम आपकी सूची में जोड़ दिए हैं।");
                if (plan) showWorkload(); else showWorkList("", hindi);
            }
        });
    }

    private void showAssistantNotes() {
        showAssistantNotes("");
    }

    private void showAssistantNotes(String initialQuery) {
        showAssistantNotes(initialQuery, null);
    }

    private void showAssistantNotes(String initialQuery, String initialFolder) {
        LinearLayout content = dialogBody();
        boolean linked = !VoiceNotes.folder(this).isEmpty();
        JSONArray entries = VoiceNotes.visible(this);
        var folders = VoiceNotes.folders(entries);
        if (initialFolder != null && !folders.contains(initialFolder)) folders.add(initialFolder);
        var labels = new ArrayList<String>();
        labels.add("All memory");
        for (String folder : folders) {
            int count = 0;
            for (int i = 0; i < entries.length(); i++) {
                JSONObject entry = entries.optJSONObject(i);
                if (entry != null && VoiceNotes.contains(entry, folder)) count++;
            }
            labels.add(folder.replace("/", " / ") + "  ·  " + count);
        }
        var picker = new android.widget.Spinner(this);
        picker.setContentDescription("Memory folder");
        var adapter = new android.widget.ArrayAdapter<>(this, android.R.layout.simple_spinner_item, labels);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        picker.setAdapter(adapter);
        if (initialFolder != null) picker.setSelection(folders.indexOf(initialFolder) + 1);
        content.addView(picker);
        java.util.function.Supplier<String> selected = () -> {
            int position = picker.getSelectedItemPosition();
            return position <= 0 ? null : folders.get(position - 1);
        };
        EditText search = field(content, "Search memory", initialQuery);
        search.setSingleLine(true);
        LinearLayout results = new LinearLayout(this);
        results.setOrientation(LinearLayout.VERTICAL);
        content.addView(results);
        var dialog = new AlertDialog.Builder(this).setTitle("Memory").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addButton(content, "File a note", true, () -> {
            String folder = selected.get();
            dialog.dismiss();
            fileMemoryNote(folder);
        });
        addButton(content, "Open schedule", false, () -> {
            dialog.dismiss();
            showWeek();
        });
        addButton(content, linked ? "Change sync folder" : "Link sync folder", false, () -> {
            dialog.dismiss();
            new AlertDialog.Builder(this).setTitle("Sync voice notes")
                .setMessage("Choose a private folder that also syncs to your Mac. Voice note text from this phone is saved there as readable files.")
                .setPositiveButton("Choose folder", (d, which) -> startActivityForResult(
                    new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                        | Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),
                    LINK_VOICE_NOTES))
                .setNegativeButton("Cancel", null).show();
        });
        if (linked) addButton(content, "Disconnect sync", false, () -> {
            linkNotesFolder("");
            dialog.dismiss();
            showAssistantNotes(initialQuery, selected.get());
        });
        Runnable render = () -> renderVoiceNotes(results, dialog, VoiceNotes.visible(this), value(search), selected.get());
        picker.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(android.widget.AdapterView<?> parent, View view, int position, long id) { render.run(); }
            @Override public void onNothingSelected(android.widget.AdapterView<?> parent) {}
        });
        search.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence text, int start, int count, int after) {}
            @Override public void onTextChanged(CharSequence text, int start, int before, int count) {
                render.run();
            }
            @Override public void afterTextChanged(Editable text) {}
        });
        render.run();
        dialog.show();
        if (linked) VoiceNotes.refresh(this, success -> runOnUiThread(() -> {
            if (!dialog.isShowing() || isDestroyed()) return;
            String selection = selected.get();
            for (String incoming : VoiceNotes.folders(VoiceNotes.visible(this))) {
                if (!folders.contains(incoming)) {
                    folders.add(incoming);
                    labels.add(incoming.replace("/", " / "));
                }
            }
            adapter.notifyDataSetChanged();
            if (selection != null) picker.setSelection(folders.indexOf(selection) + 1);
            render.run();
            if (!success) handoffMessage("Couldn’t fully sync. Showing notes available on this phone.");
        }));
    }

    private void fileMemoryNote(String folder) {
        LinearLayout form = dialogBody();
        var destination = field(form, "Folder, e.g. Plans / Hackathon", folder == null ? "" : folder.replace("/", " / "));
        var text = field(form, "What should Juno remember?", "");
        var dialog = formDialog("File a note", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (!required(destination) || !required(text)) return;
            String path = VoiceNotes.folderName(value(destination));
            if (path == null) { destination.setError("Enter a folder or a named plan."); return; }
            VoiceNotes.save(this, null, value(text), path);
            syncSavedVoiceNotes();
            dialog.dismiss();
            showAssistantNotes("", path);
        });
    }

    private void renderVoiceNotes(LinearLayout results, AlertDialog dialog, JSONArray rows, String query, String folder) {
        results.removeAllViews();
        for (int i = 0; i < rows.length(); i++) {
            JSONObject note = rows.optJSONObject(i);
            if (note == null || !VoiceNotes.contains(note, folder)
                || !AssistantCommand.noteMatches(note.optString("text"), query)) continue;
            LinearLayout row = card(results, Color.WHITE);
            if (folder == null || folder.equals("Plans")) {
                addText(row, note.optString("folder", "Notes").replace("/", " / "), 13, MUTED, true);
            }
            addText(row, note.optString("text"), 16, INK, false);
            addButton(row, "Edit note", false, () -> {
                dialog.dismiss();
                LinearLayout form = dialogBody();
                EditText field = field(form, "Note", note.optString("text"));
                AlertDialog edit = formDialog("Edit voice note", form);
                edit.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
                    if (!required(field)) return;
                    VoiceNotes.save(this, note, value(field));
                    syncSavedVoiceNotes();
                    edit.dismiss();
                    showAssistantNotes(query, folder);
                });
            });
            addButton(row, "Delete note", false, () -> confirmDelete("note", () -> {
                VoiceNotes.save(this, note, null);
                syncSavedVoiceNotes();
                dialog.dismiss();
                showAssistantNotes(query, folder);
            }));
        }
        if (results.getChildCount() == 0) addText(results,
            rows.length() == 0 ? "Say “Remember this” followed by a note to save it here." : "No matching voice notes.",
            16, MUTED, false);
    }

    private void showGeminiSetup() {
        LinearLayout content = dialogBody();
        addText(content, "Connect Gemini for web research and brainstorming in Juno. Those requests send your question to Google. Your saved work, notes, calendar and microphone audio stay outside the request.", 16, INK, false);
        EditText key = field(content, "Gemini API key", "");
        key.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        var prefs = DeskData.prefs(this);
        AlertDialog dialog = formDialog("Gemini setup", content);
        if (prefs.contains("geminiToken")) {
            addButton(content, "Remove Gemini key", false, () -> {
                prefs.edit().remove("geminiToken").remove("geminiIv").apply();
                dialog.dismiss();
            });
        }
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String secret = value(key);
            if (!GeminiAdvice.validKey(secret)) {
                key.setError("Enter a valid Gemini API key.");
                return;
            }
            try {
                var edit = prefs.edit();
                ResearchClient.storeSecret(edit, GeminiAdvice.SECRET, secret);
                edit.apply();
                dialog.dismiss();
                Toast.makeText(this, "Gemini key saved on this phone.", Toast.LENGTH_SHORT).show();
            } catch (Exception error) {
                key.setError("Couldn’t secure the key on this phone.");
            }
        });
    }

    private void showResearchSetup() {
        LinearLayout content = dialogBody();
        addText(content, "Connect a private Juno research server. Your research question and recent web context go to that server, which searches through the OpenAI API.", 16, INK, false);
        addText(content, "Your microphone audio, calendar, check-ins, and saved notes stay outside research requests.", 15, MUTED, false);
        EditText endpoint = field(content, "HTTPS endpoint ending in /research",
            getPreferences(MODE_PRIVATE).getString("researchEndpoint", ""));
        endpoint.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_URI);
        EditText token = field(content, "Research server access token", "");
        token.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        AlertDialog dialog = formDialog("Research setup", content);
        addButton(content, "Open server setup guide", false, () -> launch(new Intent(Intent.ACTION_VIEW,
            Uri.parse("https://github.com/jaitak2121-spec/Juno#web-research-setup"))));
        if (!value(endpoint).isEmpty()) addButton(content, "Disconnect research", false, () -> {
            ResearchClient.clear(this);
            dialog.dismiss();
        });
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String address = value(endpoint);
            if (!ResearchClient.validEndpoint(address)) {
                endpoint.setError("Enter the full HTTPS address ending in /research.");
                return;
            }
            String secret = value(token);
            if (!secret.matches("[\\x21-\\x7E]{24,200}") || secret.startsWith("sk-")) {
                token.setError("Enter the server’s access token, at least 24 characters. Use a separate token from your OpenAI key.");
                return;
            }
            try {
                ResearchClient.save(this, new ResearchClient.Config(address, secret));
                dialog.dismiss();
                Toast.makeText(this, "Research connection saved. Try asking a research question.", Toast.LENGTH_LONG).show();
            } catch (Exception error) {
                token.setError("Couldn’t secure the token on this device.");
            }
        });
    }

    private String researchCalendarFit(ResearchClient.Answer found) {
        if (found.prepMinutes() == 0 || found.cutoff() == null) return "";
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
            return "Allow calendar access to check whether the estimated prep time fits.";
        }
        var now = ZonedDateTime.now();
        var busy = calendarBusy(now);
        if (busy == null) return "";
        var block = Planner.firstSlotBefore(now, found.cutoff(), found.prepMinutes(), busy, planningHours());
        return block == null ? "No single " + found.prepMinutes() + "-minute calendar block fits in the next seven days before the reported cutoff."
            : "Your calendar has a single " + found.prepMinutes() + "-minute block on " + formatSlot(block)
                + " before the reported cutoff.";
    }

    private void renderResearch(LinearLayout target, AlertDialog dialog, ResearchClient.Answer found, String prompt, String fit) {
        target.removeAllViews();
        target.setVisibility(View.VISIBLE);
        if (found.partial()) addText(target, "Partial answer · some details may still need checking.", 15, ACCENT, true);
        for (var section : found.sections()) {
            var text = new android.text.SpannableString(section.text());
            for (var citation : section.citations()) text.setSpan(new android.text.style.ClickableSpan() {
                @Override public void onClick(View view) {
                    launch(new Intent(Intent.ACTION_VIEW, Uri.parse(citation.url())));
                }
            }, citation.start(), citation.end(), android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            TextView body = addText(target, "", 16, INK, false);
            body.setText(text);
            body.setLinkTextColor(ACCENT);
            body.setMovementMethod(android.text.method.LinkMovementMethod.getInstance());
        }
        if (!fit.isEmpty()) addText(target, fit, 16, ACCENT, true);
        addButton(target, "Read answer aloud", false, () -> voice.speak(spokenResearch(found)));
        addButton(target, "Save research as a note", false, () -> {
            saveAssistantNote(notesFromResearch(found));
            Toast.makeText(this, "Saved to Voice notes.", Toast.LENGTH_SHORT).show();
        });
        addButton(target, "Save an opportunity from a source", false, () -> {
            dialog.dismiss();
            chooseResearchSource(found);
        });
        int requested = AssistantCommand.parse(prompt).minutes();
        int minutes = requested > 0 ? requested : found.prepMinutes() > 0 ? found.prepMinutes() : freeMinutes;
        addButton(target, "Find " + minutes + " minutes on my calendar", false, () -> {
            dialog.dismiss();
            planBlock("Research follow-up", found.cutoff(), new Planner.Step("Prepare", minutes));
        });
    }

    private void chooseResearchSource(ResearchClient.Answer found) {
        var sources = researchSources(found);
        var urls = new ArrayList<>(sources.keySet());
        new AlertDialog.Builder(this).setTitle("Choose the official opportunity page")
            .setItems(sources.values().toArray(new String[0]), (dialog, index) ->
                opportunityForm(null, sources.get(urls.get(index)), urls.get(index)))
            .setNegativeButton("Cancel", null).show();
    }

    private java.util.Map<String, String> researchSources(ResearchClient.Answer found) {
        var sources = new java.util.LinkedHashMap<String, String>();
        for (var section : found.sections()) for (var citation : section.citations()) {
            sources.putIfAbsent(citation.url(), citation.title());
        }
        return sources;
    }

    private String notesFromResearch(ResearchClient.Answer found) {
        var note = new StringBuilder(scrubMarkdown(found.plainText()));
        researchSources(found).forEach((url, title) -> note.append("\n").append(title).append(" · ").append(url));
        return note.toString();
    }

    private String spokenResearch(ResearchClient.Answer found) {
        String text = scrubMarkdown(found.plainText());
        if (text.length() > 1100) text = text.substring(0, 1100) + ". The full answer and sources are on screen.";
        return text;
    }

    private String scrubMarkdown(String text) {
        return text.replaceAll("\\[([^\\]]+)\\]\\(https?://[^)]+\\)", "$1").replace("**", "").trim();
    }

    private void consentToPhoneSpeech(Runnable confirmed, Runnable cancelled) {
        if (getPreferences(MODE_PRIVATE).getBoolean("voiceExplained", false)) {
            confirmed.run();
            return;
        }
        new AlertDialog.Builder(this).setTitle("Use your phone’s speech recognition?")
            .setMessage("Your phone’s speech service handles the audio and may use the internet. Planner data stays in the app.")
            .setPositiveButton("Continue", (d, which) -> {
                getPreferences(MODE_PRIVATE).edit().putBoolean("voiceExplained", true).apply();
                confirmed.run();
            }).setNegativeButton("Type instead", (d, which) -> cancelled.run())
            .setOnCancelListener(d -> cancelled.run()).show();
    }

    private void showAssistantReply(LinearLayout answer, AlertDialog dialog, AssistantReply reply, boolean readAloud) {
        answer.removeAllViews();
        answer.setVisibility(View.VISIBLE);
        addText(answer, reply.answer(), 17, INK, false);
        if (reply.action() != null) addButton(answer, reply.actionLabel(), true, () -> {
            dialog.dismiss();
            reply.action().run();
        });
        addButton(answer, "Read aloud", false, () -> voice.speak(reply.answer()));
        answer.post(() -> answer.requestRectangleOnScreen(new android.graphics.Rect(0, 0, answer.getWidth(), dp(100)), false));
        if (readAloud) voice.speak(reply.answer());
    }

    private JSONObject suggestedOpportunity() {
        ZonedDateTime now = ZonedDateTime.now();
        return opportunities.stream().filter(this::active)
            .filter(item -> completed(item) < Planner.steps(item.optString("type")).size())
            .filter(item -> Deadlines.all(item).isEmpty() || Deadlines.next(item, now) != null)
            .min(Comparator.comparing((JSONObject item) -> !item.optString("state").equals("Committed"))
                .thenComparing(item -> cutoff(item) == null ? Instant.MAX : cutoff(item))).orElse(null);
    }

    private AssistantReply assistantReply(String prompt) {
        var command = AssistantCommand.parse(prompt);
        ZonedDateTime now = ZonedDateTime.now();
        return switch (command.kind()) {
            case MORNING -> new AssistantReply(morningBrief(now), "Open morning briefing", this::showMorning);
            case TODAY -> dailyReply(now);
            case FOCUS -> suggestPrep(command, AssistantCommand.normalized(prompt).contains("hackathon"));
            case CONFLICTS -> new AssistantReply("I can check your upcoming tracked blocks against Calendar.", "Review conflicts", this::showCalendarConflicts);
            case NEXT -> suggestPrep(command);
            case COMPARE -> {
                var items = activeOpportunities();
                yield new AssistantReply(items.isEmpty() ? "Save opportunities first so I can compare them."
                    : rankingSummary(rankings(items, now, readCalendar(now))), "Compare opportunities", this::chooseComparison);
            }
            case RESCUE -> new AssistantReply("I’ll check for a replacement block and review any remaining prep.",
                "Review changes", this::showReplan);
            case TARGETS -> {
                var today = Progress.period(now.toLocalDate(), now.getZone(), false);
                var week = Progress.period(now.toLocalDate(), now.getZone(), true);
                yield new AssistantReply("Today, " + progressSummary(today) + ". This week, " + progressSummary(week) + ".",
                    "Open targets and progress", this::showTargets);
            }
            case PREFERENCES -> new AssistantReply("You can review your topics and available hours in Assistant preferences.",
                "View preferences", this::showPreferences);
            case DEADLINES -> deadlineReply(now);
            case WEEK -> weeklyReply(now);
            case REVIEW -> {
                long since = now.minusDays(7).toInstant().toEpochMilli();
                long minutes = Math.round(sessions.stream().filter(s -> s.optLong("endedAt") >= since)
                    .mapToLong(s -> s.optLong("seconds")).sum() / 60.0);
                yield new AssistantReply("You logged " + minutes + " prep minutes in the last seven days.",
                    "Open weekly review", () -> showWeeklyReview(now));
            }
            case RADAR -> {
                long changes = radarSources.stream().filter(source -> RadarJob.result(this, source.optString("id")).optBoolean("changed")).count();
                yield new AssistantReply("You’re following " + radarSources.size() + " sources. " + changes + " watched pages have changes to review.",
                    "Open radar", this::showRadar);
            }
            case CHECK_IN -> new AssistantReply("Your check-in is ready to review. Tap Save when it looks right.",
                "Review check-in", () -> checkInForm(todayCheckIn(), command.mood(), command.energy()));
            case REMOTE -> new AssistantReply("Open Control Mac to connect through AVNC and Tailscale.",
                "Open Remote Laptop", this::showRemoteLaptop);
            case HELP -> new AssistantReply("Ask me what’s due, how to use your next 20 minutes, or how your week looks.", null, null);
        };
    }

    private void checkScreenLink(String host) {
        if (!isTailscaleMacAddress(host) || host.endsWith(".ts.net")) {
            handoffMessage("Enter the Mac’s 100.x Tailscale IP to test Screen Sharing.");
            return;
        }
        Toast.makeText(this, "Checking Screen Sharing…", Toast.LENGTH_SHORT).show();
        new Thread(() -> {
            String status;
            try {
                boolean ready = RemoteLink.check(() -> RemoteLink.screenReady(host, 5900));
                status = ready ? "Screen Sharing answered at " + host + ". Tap Control Mac to sign in with AVNC."
                    : "The Mac answered without a VNC greeting. Check Screen Sharing under General → Sharing.";
            } catch (Exception unavailable) {
                status = "Screen Sharing didn’t answer at " + host + ". Check Tailscale on both devices and keep the Mac awake. If Check Mac connection works, check General → Sharing → Screen Sharing on the Mac.";
            }
            String message = status;
            runOnUiThread(() -> {
                if (!isDestroyed() && !isFinishing()) handoffMessage(message);
            });
        }, "juno-screen-check").start();
    }

    private void showRemoteLaptop() {
        LinearLayout content = dialogBody();
        addText(content, "See your Mac screen and use its apps from your phone.", 16, INK, false);
        addText(content, "Connect both devices to the same Tailscale network and turn on Screen Sharing on your Mac.", 15, MUTED, false);
        var preferences = getPreferences(MODE_PRIVATE);
        var sync = DeskData.prefs(this);
        String away = sync.getString("awayHost", "");
        String saved = preferences.getString("remoteMacTailscaleAddress", "");
        EditText address = field(content, "Mac’s Tailscale IP or full name",
            saved.isEmpty() ? away : saved);
        if (!away.isEmpty() && !saved.isEmpty() && !away.equals(saved)) {
            addText(content, "Screen control uses a different address than Mac jobs (" + away + ").", 15, MUTED, false);
            addButton(content, "Use paired Mac for screen control", false, () -> {
                address.setText(away);
                preferences.edit().putString("remoteMacTailscaleAddress", away).apply();
            });
        }
        address.setSingleLine();
        address.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_URI);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Remote laptop").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addButton(content, "Control Mac", true, () -> {
            String host = value(address).toLowerCase(java.util.Locale.ROOT);
            if (!isTailscaleMacAddress(host)) {
                address.setError("Enter your Mac’s Tailscale IPv4 address or full .ts.net name.");
                return;
            }
            preferences.edit().putString("remoteMacTailscaleAddress", host).apply();
            // Builder.authority escapes the port separator, which AVNC rejects.
            Uri destination = Uri.parse("vnc://" + host + ":5900/");
            Intent connection = new Intent(Intent.ACTION_VIEW, destination).setPackage("com.gaurav.avnc");
            try {
                startActivity(connection);
                dialog.dismiss();
            } catch (android.content.ActivityNotFoundException | SecurityException error) {
                new AlertDialog.Builder(this).setTitle("Open AVNC to control your Mac")
                    .setMessage("Your Mac address is saved. Install AVNC from Google Play, then tap Control Mac again.")
                    .setPositiveButton("Open Google Play", (d, which) -> openAvncStore())
                    .setNegativeButton("Close", null).show();
            }
        });
        addButton(content, "Check Screen Sharing", false, () -> checkScreenLink(value(address)));
        addButton(content, "Get AVNC on Google Play", false, this::openAvncStore);
        addButton(content, "Get Tailscale on Google Play", false, () -> launch(new Intent(Intent.ACTION_VIEW,
            Uri.parse("https://play.google.com/store/apps/details?id=com.tailscale.ipn"))));
        if (!saved.isEmpty()) addButton(content, "Clear screen address override", false, () -> {
            preferences.edit().remove("remoteMacTailscaleAddress").apply();
            address.setText(away);
        });
        addText(content, "Away Mode", 18, INK, true);
        addText(content, away.isEmpty() ? "Enable Away Mode on your Mac first. Enter its Tailscale IPv4 above to use your existing pairing over mobile data." :
            "Tailscale · " + away + " · " + accountStatus, 15, MUTED, false);
        if (sync.contains("privateSyncToken")) {
            addButton(content, "Check Mac connection", false, this::checkMacService);
        }
        addText(content, "For phone jobs after a restart, enable Start Juno at login in the Mac’s Away Mode menu. Close the dashboard instead of quitting Juno.", 14, MUTED, false);
        addButton(content, "Use Away Mode / check Mac", false, () -> {
            String ip = value(address);
            if (!isTailscaleMacAddress(ip) || ip.endsWith(".ts.net")) {
                address.setError("Enter the Mac’s 100.x Tailscale IPv4 address.");
                return;
            }
            if (!sync.contains("privateSyncToken")) { dialog.dismiss(); showPrivateAccount(); return; }
            dialog.dismiss();
            checkAway(ip);
        });
        if (!away.isEmpty()) addButton(content, "Return to original pairing", false, () -> {
            accountGeneration++;
            sync.edit().remove("awayHost").apply();
            accountStatus = "Checking original pairing…";
            dialog.dismiss();
            syncAccount();
        });
        addText(content, "In Away Mode, use Talk to Juno. Say “Scroll down on my Mac”, “Next tab on my Mac” or “Open Calculator on my Mac”. These run without another confirmation.", 14, MUTED, false);
        int pending = sync.getStringSet("waitingJobs", java.util.Collections.emptySet()).size();
        if (pending > 0) addButton(content, "Cancel phone retries (" + pending + ")", false, () -> {
            accountGeneration++;
            sync.edit().remove("waitingJobs").apply();
            dialog.dismiss();
        });
        addButton(content, "Send a Mac job", false, this::chooseMacJob);
        addButton(content, "View Mac jobs", false, this::showMacPlanJobs);
        dialog.show();
        dialog.getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN);
    }

    private static boolean isTailscaleMacAddress(String host) {
        String dnsLabel = "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?";
        if (host.matches(dnsLabel + "\\." + dnsLabel + "\\.ts\\.net")) return true;
        if (!host.matches("100(?:\\.(?:0|[1-9][0-9]{0,2})){3}")) return false;
        String[] octets = host.split("\\.");
        int second = Integer.parseInt(octets[1]);
        return second >= 64 && second <= 127 && Integer.parseInt(octets[2]) <= 255
            && Integer.parseInt(octets[3]) <= 255;
    }

    private void openAvncStore() {
        launch(new Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=com.gaurav.avnc")));
    }

    private AssistantReply suggestPrep(AssistantCommand command) {
        return suggestPrep(command, false);
    }

    private AssistantReply suggestPrep(AssistantCommand command, boolean hackathon) {
        return suggestPrep(command, hackathon, false);
    }

    private AssistantReply suggestPrep(AssistantCommand command, boolean hackathon, boolean hindi) {
        int time = command.minutes() > 0 ? command.minutes() : freeMinutes;
        int energy = command.energy() > 0 ? command.energy() : energyToday();
        JSONObject opportunity = hackathon ? activeOpportunities().stream()
            .filter(row -> "Hackathon".equals(row.optString("type")) && completed(row) < Planner.steps("Hackathon").size())
            .filter(row -> cutoff(row) == null || cutoff(row).isAfter(Instant.now()))
            .min(Comparator.comparing(row -> cutoff(row) == null ? Instant.MAX : cutoff(row))).orElse(null) : suggestedOpportunity();
        if (hackathon && opportunity == null) return new AssistantReply("Save a hackathon with preparation left, then try again.",
            "Open opportunities", () -> { tab = 1; render(); });
        boolean goal = opportunity == null;
        JSONObject item = goal ? goals.stream().filter(row -> !row.optBoolean("done")).findFirst().orElse(null) : opportunity;
        if (item == null) return new AssistantReply(hindi ? "पहले कोई गोल या अवसर सेव कर लो, फिर उसके लिए फोकस सेशन शुरू कर सकते हैं।"
            : "Save an opportunity or choose a weekly goal action, and I’ll suggest a prep session.",
            "Save an opportunity", () -> opportunityForm(null, "", ""));
        Planner.Step full = goal ? goalStep(item) : nextStep(item);
        Planner.Step fit = Planner.fit(full, time, energy);
        String title = item.optString("title");
        String answer = hindi ? title + " के लिए " + fit.minutes() + " मिनट रख लेते हैं। " + fit.label()
            + "। शुरू करने के लिए बोलो, हाँ, फोकस शुरू करो।"
            : "Spend " + fit.minutes() + " minutes on " + title + ". " + fit.label() + ".";
        return new AssistantReply(answer,
            "Start prep session", () -> startSession(item, full, fit, goal));
    }

    private AssistantReply deadlineReply(ZonedDateTime now) {
        JSONObject match = null;
        Deadlines.Date nearest = null;
        for (JSONObject entry : opportunities) {
            if (!active(entry)) continue;
            var date = Deadlines.next(entry, now);
            if (date != null && (nearest == null || date.at().isBefore(nearest.at()))) {
                match = entry;
                nearest = date;
            }
        }
        if (nearest == null) return new AssistantReply("You have no upcoming dates on your active opportunities.", "Open saved opportunities",
            () -> { tab = 1; render(); });
        JSONObject entry = match;
        return new AssistantReply(entry.optString("title") + " has the next date. " + nearest.label() + ".",
            "Open prep checklist", () -> opportunityDetails(entry));
    }

    private AssistantReply dailyReply(ZonedDateTime now) {
        return dailyReply(now, false);
    }

    private AssistantReply dailyReply(ZonedDateTime now, boolean hindi) {
        var requests = dailyRequests(now);
        if (requests.isEmpty()) return new AssistantReply(hindi ? "आज का प्लान बनाने के लिए कोई गोल चुन लो या कोई अवसर सेव करो।"
            : "Choose a weekly goal action or commit to an opportunity to get a daily plan.",
            "Open today’s plan", this::showDailyPlan);
        var busy = readCalendar(now);
        String answer;
        if (busy == null) {
            answer = hindi ? "पहले " + requests.get(0).title() + " पर काम करो। समय देखने के लिए आज का प्लान खोलो।"
                : "Your first priority is " + requests.get(0).title() + ". Open today’s plan to check your calendar.";
        } else {
            var first = Planner.today(now, requests, busy, planningHours()).stream()
                .filter(block -> block.start() != null).min(Comparator.comparing(Planner.Block::start)).orElse(null);
            if (hindi) answer = first == null ? "आज कोई फोकस स्लॉट खाली नहीं मिला।"
                : first.start().format(DateTimeFormatter.ofPattern("h:mm a")) + " पर " + first.request().title()
                    + " के लिए " + first.request().step().minutes() + " मिनट मिल रहे हैं। " + first.request().step().label() + "।";
            else answer = first == null ? "No focus block fits today within your available hours and cutoffs."
                : "Start with " + first.request().title() + ". " + first.request().step().label()
                    + " for " + first.request().step().minutes() + " minutes at "
                    + first.start().format(DateTimeFormatter.ofPattern("h:mm a")) + ".";
        }
        return new AssistantReply(hindi ? answer : answer + " " + deadlineReply(now).answer(), "Open today’s plan", this::showDailyPlan);
    }

    private AssistantReply weeklyReply(ZonedDateTime now) {
        return weeklyReply(now, false);
    }

    private AssistantReply weeklyReply(ZonedDateTime now, boolean hindi) {
        var requests = weeklyRequests(now, selectedWeeklyGoal());
        String answer;
        if (requests.isEmpty()) {
            answer = hindi ? "हफ्ते का प्लान बनाने के लिए पहले कोई गोल चुन लो या अवसर सेव करो।"
                : "Choose a weekly goal action or commit to an opportunity to get a weekly plan.";
        } else {
            int minutes = requests.stream().mapToInt(request -> request.step().minutes()).sum();
            answer = hindi ? "इस हफ्ते " + requests.size() + " काम हैं। तैयारी में करीब " + minutes + " मिनट लगेंगे।"
                : "I found " + minutes + " minutes of prep across " + requests.size() + " actions this week.";
            var busy = readCalendar(now);
            if (busy != null) {
                var first = Planner.week(now, requests, busy, planningHours()).stream().filter(block -> block.start() != null)
                    .min(Comparator.comparing(Planner.Block::start)).orElse(null);
                if (hindi) answer += first == null ? " कैलेंडर में कोई स्लॉट नहीं मिला।"
                    : " " + first.request().title() + " से शुरू करो। खाली समय है " + formatSlot(first.start()) + "।";
                else answer += first == null ? " I didn’t find a block that fits around your calendar."
                    : " Start with " + first.request().title() + " on " + formatSlot(first.start()) + ".";
            }
        }
        return new AssistantReply(answer, "Open weekly plan", this::showWeek);
    }

    private void applyHandoff(JSONObject file, boolean includeMood) {
        var lists = file.optJSONObject("workLists");
        getPreferences(MODE_PRIVATE).edit().putString("macWorkList", lists == null ? "" : lists.optString("mac")).apply();
        mergeRows(opportunities, file.optJSONArray("opportunities"), "id");
        mergeRows(goals, file.optJSONArray("goals"), "id");
        mergeRows(sessions, file.optJSONArray("sessions"), "id");
        mergeRows(targets, file.optJSONArray("targets"), "id");
        mergeRows(focus, file.optJSONArray("focus"), "id");
        sessions.sort(Comparator.comparingLong((JSONObject row) -> row.optLong("endedAt")).reversed());
        if (includeMood) {
            mergeRows(checkIns, file.optJSONArray("checkIns"), "date");
            checkIns.sort(Comparator.comparing((JSONObject row) -> row.optString("date")).reversed());
        }
        getPreferences(MODE_PRIVATE).edit()
            .putString("opportunities", new JSONArray(opportunities).toString())
            .putString("goals", new JSONArray(goals).toString())
            .putString("sessions", new JSONArray(sessions).toString())
            .putString("targets", new JSONArray(targets).toString())
            .putString("focus", new JSONArray(focus).toString())
            .putString("checkIns", new JSONArray(checkIns).toString()).apply();
        ReminderReceiver.update(this, false);
        render();
    }

    private void mergeRows(List<JSONObject> local, JSONArray incoming, String identity) {
        var merged = Handoff.merge(local, incoming, identity);
        local.clear();
        local.addAll(merged);
    }

    private int energyToday() {
        JSONObject today = todayCheckIn();
        return today == null ? 3 : today.optInt("energy", 3);
    }

    private Planner.Step estimate(String type, Planner.Step step) {
        var samples = new ArrayList<Long>();
        for (JSONObject session : sessions) {
            if (session.optBoolean("completed") && !session.optBoolean("goal") &&
                type.equals(session.optString("type")) && step.label().equals(session.optString("step"))
                && session.optLong("seconds") >= 60) samples.add(session.optLong("seconds"));
        }
        if (samples.isEmpty()) return step;
        samples.sort(Long::compare);
        int minutes = (int) Math.round(samples.get(samples.size() / 2) / 300.0) * 5;
        return new Planner.Step(step.label(), Math.max(5, Math.min(120, minutes)));
    }

    private JSONObject activeSession() {
        try {
            return new JSONObject(getPreferences(MODE_PRIVATE).getString("activeSession", "{}"));
        } catch (JSONException error) {
            return new JSONObject();
        }
    }

    private void startSession(JSONObject item, Planner.Step next, Planner.Step suggested, boolean goal) {
        startSession(item, next, suggested, goal, "");
    }

    private void startSession(JSONObject item, Planner.Step next, Planner.Step suggested, boolean goal, String focusId) {
        if (!activeSession().optString("id").isEmpty()) {
            Toast.makeText(this, "You already have a prep session running.", Toast.LENGTH_SHORT).show();
        } else {
            var session = new JSONObject();
            DeskData.touch(session);
            put(session, "itemId", item.optString("id"));
            put(session, "type", item.optString("type"));
            put(session, "title", item.optString("title"));
            put(session, "step", next.label());
            put(session, "suggestion", suggested.label());
            put(session, "goal", goal);
            if (!focusId.isEmpty()) put(session, "focusId", focusId);
            put(session, "planned", suggested.minutes());
            put(session, "startedAt", System.currentTimeMillis());
            put(session, "elapsedStart", android.os.SystemClock.elapsedRealtime());
            getPreferences(MODE_PRIVATE).edit().putString("activeSession", session.toString()).apply();
        }
        tab = 0;
        render();
        var current = pageScroll;
        current.post(() -> current.scrollTo(0, 0));
    }

    private long elapsedSession(JSONObject session) {
        long elapsed = android.os.SystemClock.elapsedRealtime() - session.optLong("elapsedStart");
        long wall = System.currentTimeMillis() - session.optLong("startedAt");
        return Math.max(0, Math.abs(elapsed - wall) < 60_000 ? elapsed : wall);
    }

    private void showActiveSession() {
        JSONObject session = activeSession();
        if (session.optString("id").isEmpty()) return;
        LinearLayout card = card(page, TINT);
        addText(card, "Prep session · " + session.optInt("planned") + " min planned", 15, ACCENT, true);
        addText(card, session.optString("title"), 22, INK, true);
        addText(card, session.optString("suggestion"), 16, INK, false);
        var clock = new android.widget.Chronometer(this);
        clock.setBase(android.os.SystemClock.elapsedRealtime() - elapsedSession(session));
        clock.setTextColor(ACCENT);
        clock.setTextSize(26);
        card.addView(clock);
        clock.start();
        clock.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewAttachedToWindow(View view) { clock.start(); }
            @Override public void onViewDetachedFromWindow(View view) { clock.stop(); }
        });
        addButton(card, "Finish and log time", true, () -> finishSession(session));
        addButton(card, "Discard session", false, () -> confirmDelete("session", () -> {
            getPreferences(MODE_PRIVATE).edit().remove("activeSession").apply();
            render();
        }));
    }

    private void finishSession(JSONObject session) {
        boolean goal = session.optBoolean("goal");
        boolean work = "Work list".equals(session.optString("type"));
        JSONObject item = (goal ? goals : opportunities).stream()
            .filter(row -> session.optString("itemId").equals(row.optString("id"))).findFirst().orElse(null);
        boolean same = item != null && (goal ? !item.optBoolean("done") && goalStep(item).label().equals(session.optString("step"))
            : completed(item) < Planner.steps(item.optString("type")).size()
                && nextStep(item).label().equals(session.optString("step")));
        var dialog = new AlertDialog.Builder(this).setTitle("Log this session")
            .setMessage("Save your time. If you finished the whole step, you can mark it done.")
            .setPositiveButton("Save time", (d, which) -> recordSession(session, null))
            .setNegativeButton("Cancel", null);
        if (same || work && workTasks().contains(session.optString("title"))) {
            dialog.setNeutralButton("Save and mark done", (d, which) -> recordSession(session, work ? workTask(session.optString("title")) : item));
        }
        dialog.show();
    }

    private void recordSession(JSONObject session, JSONObject item) {
        if (!session.optString("id").equals(activeSession().optString("id"))) return;
        long ended = System.currentTimeMillis();
        put(session, "endedAt", ended);
        put(session, "seconds", elapsedSession(session) / 1000L);
        put(session, "completed", item != null);
        session.remove("elapsedStart");
        sessions.add(0, session);
        var storage = getPreferences(MODE_PRIVATE).edit().remove("activeSession")
            .putString("sessions", new JSONArray(sessions).toString());
        if (item != null) {
            DeskData.touch(item);
            if ("Work list".equals(session.optString("type"))) {
                String list = getPreferences(MODE_PRIVATE).getString("workList", "");
                storage.putString("workList", java.util.Arrays.stream(list.split("\\R", -1))
                    .filter(line -> !line.trim().equals(item.optString("title")))
                    .collect(java.util.stream.Collectors.joining("\n")));
            } else if (session.optBoolean("goal")) {
                put(item, "done", true);
                put(item, "completedAt", ended);
                storage.putString("goals", new JSONArray(goals).toString());
            } else {
                setPrepProgress(item, completed(item) + 1);
                storage.putString("opportunities", new JSONArray(opportunities).toString());
            }
            var block = focusRow(session.optString("focusId"));
            if (block != null && block.optLong("doneAt") == 0) {
                put(block, "doneAt", ended);
                DeskData.touch(block);
                storage.putString("focus", new JSONArray(focus).toString());
            }
        }
        storage.apply();
        render();
    }

    private void showRadar() {
        LinearLayout content = dialogBody();
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Opportunity radar").setView(scroll(content))
            .setNegativeButton("Close", null).create();
        addButton(content, "Follow an RSS or Atom feed", true, () -> { dialog.dismiss(); radarForm("", false); });
        addButton(content, "Watch a page for changes", false, () -> { dialog.dismiss(); radarForm("", true); });
        if (!radarSources.isEmpty()) addButton(content, "Check sources now", false, () -> {
            RadarJob.refresh(this);
            Toast.makeText(this, "Check queued. Reopen Radar in a moment to see updates.", Toast.LENGTH_LONG).show();
            dialog.dismiss();
        });
        var seen = new java.util.HashSet<String>();
        for (JSONObject source : radarSources) {
            String id = source.optString("id");
            JSONObject result = RadarJob.result(this, id);
            LinearLayout row = card(content, Color.WHITE);
            addText(row, source.optString("title"), 20, INK, true);
            if (!source.optString("filter").isEmpty()) addText(row, "Match · " + source.optString("filter"), 15, MUTED, false);
            long checked = result.optLong("checkedAt");
            addText(row, checked == 0 ? "Waiting for first check" : "Checked " + formatSlot(
                Instant.ofEpochMilli(checked).atZone(ZoneId.systemDefault())), 14, MUTED, false);
            if (result.has("error")) addText(row, result.optString("error"), 15, MUTED, false);
            if (source.optBoolean("watch")) {
                if (result.optBoolean("changed")) {
                    addText(row, "Source changed · verify any new date on the official page", 15, ACCENT, true);
                    addText(row, "Before: " + excerpt(result.optString("before")), 14, MUTED, false);
                    addButton(row, "Mark reviewed", false, () -> { RadarJob.markRead(this, id); dialog.dismiss(); showRadar(); });
                }
                if (result.has("excerpt")) addText(row, "Latest: " + excerpt(result.optString("excerpt")), 15, INK, false);
            } else {
                JSONArray entries = result.optJSONArray("entries");
                if (entries != null && entries.length() == 0) addText(row, "No matching entries.", 15, MUTED, false);
                for (int i = 0; entries != null && i < entries.length(); i++) {
                    JSONObject entry = entries.optJSONObject(i);
                    if (entry == null || !seen.add(entry.optString("link"))) continue;
                    boolean saved = opportunities.stream().anyMatch(item -> item.optString("link").equals(entry.optString("link")));
                    addText(row, entry.optString("title"), 16, INK, true);
                    if (saved) addText(row, "Saved", 14, MUTED, false);
                    else addButton(row, "Save match", false, () -> {
                        dialog.dismiss();
                        opportunityForm(null, entry.optString("title"), entry.optString("link"));
                    });
                }
            }
            addButton(row, "Open source", false, () -> launch(new Intent(Intent.ACTION_VIEW, Uri.parse(source.optString("url")))));
            addButton(row, "Remove source", false, () -> confirmDelete("source", () -> {
                radarSources.remove(source);
                save("radarSources", radarSources);
                getPreferences(MODE_PRIVATE).edit().remove("radar:" + id).apply();
                RadarJob.schedule(this);
                dialog.dismiss();
                showRadar();
            }));
        }
        dialog.show();
    }

    private String excerpt(String text) {
        return text.isEmpty() ? "Watched text missing" : text;
    }

    private void radarForm(String url, boolean watch) {
        LinearLayout form = dialogBody();
        EditText title = field(form, "Source name", Uri.parse(url).getHost());
        EditText address = field(form, watch ? "Page URL" : "Feed URL", url);
        address.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_URI);
        EditText filter = field(form, watch ? "Text near the deadline, e.g. registration closes" : "Filter by a word or phrase (optional)", "");
        Spinner format = watch ? null : select(form, "Format", new String[]{"Any format", "Online", "In person"}, 0);
        AlertDialog dialog = formDialog(watch ? "Watch a page" : "Follow a feed", form);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            if (!required(title) || (watch && !required(filter))) return;
            if (!RadarJob.isHttps(value(address))) {
                address.setError("Enter an HTTPS address");
                return;
            }
            if (radarSources.size() >= 12) {
                address.setError("Remove a source before adding another.");
                return;
            }
            var source = new JSONObject();
            put(source, "title", value(title));
            put(source, "url", value(address));
            put(source, "filter", value(filter));
            if (format != null) put(source, "format", format.getSelectedItem().toString());
            put(source, "watch", watch);
            DeskData.touch(source);
            radarSources.add(source);
            save("radarSources", radarSources);
            RadarJob.schedule(this);
            RadarJob.refresh(this);
            dialog.dismiss();
            showRadar();
        });
    }

    private void heading(String title, String subtitle) {
        var heading = addText(page, title, 37, INK, true);
        heading.setLetterSpacing(-0.035f);
        if (android.os.Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
        addText(page, subtitle, 16, MUTED, false);
    }

    private void section(LinearLayout parent, String title) {
        var label = addText(parent, title, 21, INK, true);
        label.setPadding(0, dp(18), 0, dp(2));
        if (android.os.Build.VERSION.SDK_INT >= 28) label.setAccessibilityHeading(true);
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private LinearLayout column() {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }

    private LinearLayout card(LinearLayout parent, int color) {
        LinearLayout view = column();
        view.setPadding(dp(16), dp(11), dp(16), dp(14));
        view.setBackground(surface(color, 20, color == Color.WHITE ? BORDER : 0));
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = dp(14);
        parent.addView(view, params);
        return view;
    }

    private TextView addText(LinearLayout parent, String text, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextSize(size);
        view.setTextColor(color);
        if (bold) view.setTypeface(Typeface.create(size >= 20 ? "sans-serif" : "sans-serif-medium",
            size >= 20 ? Typeface.BOLD : Typeface.NORMAL));
        view.setPadding(0, dp(5), 0, dp(5));
        view.setLineSpacing(dp(2), 1);
        parent.addView(view, new LinearLayout.LayoutParams(-1, -2));
        return view;
    }

    private Button button(String label, boolean primary, Runnable action) {
        Button button = new Button(this);
        button.setText(label);
        button.setTextSize(14);
        button.setAllCaps(false);
        button.setMinHeight(dp(48));
        button.setTextColor(primary ? Color.WHITE : INK);
        button.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        button.setStateListAnimator(null);
        button.setPadding(dp(12), dp(8), dp(12), dp(8));
        button.setBackground(pressable(primary ? ACCENT : PAPER, 13, primary ? 0 : BORDER));
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private DeskIcon icon(DeskIcon.Glyph glyph, int size, int color) {
        return new DeskIcon(glyph, dp(size), color);
    }

    private GradientDrawable surface(int color, int radius, int stroke) {
        var background = new GradientDrawable();
        background.setColor(color);
        background.setCornerRadius(dp(radius));
        if (stroke != 0) background.setStroke(dp(1), stroke);
        return background;
    }

    private android.graphics.drawable.RippleDrawable pressable(int color, int radius, int stroke) {
        return new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(0x28005b90),
            surface(color, radius, stroke), null);
    }

    private boolean roomForColumns() {
        var configuration = getResources().getConfiguration();
        return configuration.screenWidthDp >= 360 && configuration.fontScale < 1.25f;
    }

    private boolean roomForCompactColumns() {
        var configuration = getResources().getConfiguration();
        return configuration.screenWidthDp >= 320 && configuration.fontScale < 1.18f;
    }

    private LinearLayout actionRow(LinearLayout parent) {
        return actionRow(parent, roomForColumns());
    }

    private LinearLayout actionRow(LinearLayout parent, boolean sideBySide) {
        var row = column();
        if (sideBySide) {
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setBaselineAligned(false);
        }
        parent.addView(row, new LinearLayout.LayoutParams(-1, -2));
        return row;
    }

    private void addAction(LinearLayout parent, View view) {
        boolean row = parent.getOrientation() == LinearLayout.HORIZONTAL;
        var params = new LinearLayout.LayoutParams(row ? 0 : -1, -2, row ? 1 : 0);
        params.topMargin = dp(8);
        if (row && parent.getChildCount() > 0) params.leftMargin = dp(8);
        parent.addView(view, params);
    }

    private void addCompactAction(LinearLayout parent, String label, DeskIcon.Glyph glyph, Runnable action) {
        var item = button(label, false, action);
        item.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        item.setCompoundDrawablesRelativeWithIntrinsicBounds(icon(glyph, 18, ACCENT), null, null, null);
        item.setCompoundDrawablePadding(dp(6));
        addAction(parent, item);
    }

    private void addButton(LinearLayout parent, String label, boolean primary, Runnable action) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = dp(8);
        parent.addView(button(label, primary, action), params);
    }

    private LinearLayout dialogBody() {
        LinearLayout form = column();
        form.setPadding(dp(18), dp(4), dp(18), dp(14));
        return form;
    }

    private ScrollView scroll(LinearLayout content) {
        ScrollView scroll = new ScrollView(this);
        scroll.addView(content);
        return scroll;
    }

    private AlertDialog formDialog(String title, LinearLayout form) {
        return new AlertDialog.Builder(this).setTitle(title).setView(scroll(form))
            .setPositiveButton("Save", null).setNegativeButton("Cancel", null).show();
    }

    private EditText field(LinearLayout form, String label, String value) {
        TextView caption = addText(form, label, 14, MUTED, true);
        EditText input = new EditText(this);
        input.setId(View.generateViewId());
        caption.setLabelFor(input.getId());
        input.setText(value);
        input.setTextSize(16);
        input.setTextColor(INK);
        input.setHintTextColor(MUTED);
        var background = new android.graphics.drawable.StateListDrawable();
        background.addState(new int[]{android.R.attr.state_focused}, surface(Color.WHITE, 12, ACCENT));
        background.addState(new int[]{}, surface(PAPER, 12, BORDER));
        input.setBackground(background);
        input.setPadding(dp(11), dp(9), dp(11), dp(9));
        input.setMinHeight(dp(48));
        form.addView(input, new LinearLayout.LayoutParams(-1, -2));
        return input;
    }

    private Spinner select(LinearLayout form, String label, String[] items, int index) {
        TextView caption = addText(form, label, 14, MUTED, true);
        Spinner spinner = new Spinner(this);
        spinner.setId(View.generateViewId());
        caption.setLabelFor(spinner.getId());
        ArrayAdapter<String> adapter = new ArrayAdapter<>(this, android.R.layout.simple_spinner_item, items);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        spinner.setAdapter(adapter);
        spinner.setMinimumHeight(dp(48));
        spinner.setSelection(index);
        form.addView(spinner, new LinearLayout.LayoutParams(-1, -2));
        return spinner;
    }

    private int index(String[] options, String value) {
        for (int i = 0; i < options.length; i++) if (options[i].equals(value)) return i;
        return 0;
    }

    private String value(EditText input) {
        return input.getText().toString().trim();
    }

    private boolean required(EditText input) {
        if (!value(input).isEmpty()) return true;
        input.setError("Enter a value");
        input.requestFocus();
        return false;
    }
}
