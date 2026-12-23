# Juno

Voice control for your Mac and a planner for your Mac and Android. Say **“Juno”** to open apps, work with your schedule, or turn an opportunity into tasks.

[Roadmap and live test checklist](JUNO_ROADMAP.md)

## Download

- [Android APK](https://github.com/jaitak2121-spec/Juno/releases/latest/download/Juno-Android.apk) · Android 8.0 or later, debug build
- [Mac voice assistant ZIP](https://github.com/jaitak2121-spec/Juno/releases/latest/download/Juno-Mac.zip) · macOS 13 or later. From 0.12.1, opt into Juno Listener to wake the main app after quitting.
- [Desktop companion ZIP](https://github.com/jaitak2121-spec/Juno/releases/latest/download/Juno-Desktop.zip) · Python 3.9+ with Tkinter. On macOS, extract the ZIP and open **Open Juno.command**. You can also run `python3 opportunity_desk.py` from the extracted folder.

### Updating to Juno

Install the APK over your existing Android app. On Mac, quit the old assistant and keep only one copy in Applications. Existing shortcut URLs still work. Older update checkers may miss the renamed files, so use the downloads above for this update. The Mac ZIP contains a locally signed assistant and the voice matching installer. [Desktop Control](desktop/mac/desktop-control/JUNO.md) builds separately.

## Local bilingual voices

Juno uses [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) Heart for English and Beta for Hindi. It chooses a voice from the reply text. Common Romanized Hindi phrases are converted to Devanagari for speech only. Mixed replies can change voices at clause boundaries. Try “Let's chat” or “Baat karte hain”. Speech recognition still uses the language in Voice setup. Gemini chat has separate network and quota requirements.

- Mac users can run `sh desktop/mac/install-bilingual-voices.command` once from this checkout with Python 3.13. The installer downloads verified models from [Kokoro ONNX](https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.0) to the user’s Application Support folder. Desktop Control offers **Heart + Beta · Automatic** under the local voice picker.
- The Android build bundles [Sherpa ONNX’s multilingual Kokoro v1.0 pack](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models). Leave room for the APK and extracted model files. The first reply may take longer while it loads. If the local engine fails to start, Juno tries an installed offline voice.
- The models generate speech locally. Audio previews and model weights are excluded from Git.

## Use it

Juno's Aurora theme uses a graphite-and-violet Mac workspace, a matching Android palette, and animated voice halos that change with listening, thinking, and speaking. Motion follows the system's reduced-motion setting. The native design takes cues from [BoardUI](https://boardui.com/) for the schedule and grouped workspace, [Kobra](https://kobra.systems/) for compact agent controls, and [beUI](https://beui.dev/) and [Transitions](https://transitions.dev/) for state-driven motion. [Bencho](https://bencho.dev/) and [Evil Charts](https://evilcharts.com/) are references for interactive planning and progress displays.

- On Mac, choose **Desktop voice control** to open Juno Desktop Control. Follow the microphone, screen, and Accessibility setup, then try the push-to-talk shortcut in its menu. Start with a dry run to preview an action. The source and Mac build steps are in [desktop/mac/desktop-control](desktop/mac/desktop-control/JUNO.md).
- Select **Start chat** or say **“Let’s chat”** for a conversation with Gemini, including follow-up questions in English, Hindi or Hinglish. **End chat** clears the conversation from Juno. Gemini receives the chat text and recent turns. Saved plans, notes and calendar data stay in Juno.
- Open **Memory** to see your saved notes. Say or type **“Remember that I study best after lunch,”** then later ask **“What do you remember about lunch?”** Ask **“What’s my plan?”** to check your work list and priorities.
- Memory includes **Personality**, **Plans**, **Schedule**, and **Notes**. Say **“I study best after lunch”** to record that preference, or **“Save in plan Hackathon: draft the demo”** to file a note in a named plan. Use **File a note** to create another folder. Memory notes can sync using the existing linked notes folder. Open **Schedule** for the current calendar and upcoming work; on Mac, confirmed calendar changes refresh the schedule.
- On Mac, Juno launches into the menu bar after setup. With local wake enabled and microphone and speech permissions granted, say **“Juno”** to start a background conversation. A small, fixed voice indicator displays Listening, Thinking, or Speaking while the main window is closed. Say **“Goodbye”** to end it. Say **“Show my plan”**, **“Show my schedule”**, or **“Show my memory”** to open the appropriate view. You can also choose **Open Juno** from the menu-bar icon. For wake after the main app quits, enable [Juno Listener](#juno-listener).

- To enroll once for Android and Mac, save your name and enroll your voice on either device. Link the same shared plan on both devices. On Android open **Desk settings → Connect phone / laptop**. On Mac open **Connect phone**. Choose **Transfer name and voice → Share my profile** on the enrolled device, let the file sync, then choose **Use transfer code** on the other device and enter the code shown. The linked file carries an encrypted copy of your name and voice embeddings. Keep the code private. On Mac, install the voice matching runtime once. Set up **“Hey Juno”** in macOS Vocal Shortcuts if you want wake-by-voice.
- Open **Workload manager** under **Today → Planning** on Android or in the Mac sidebar. Say **“Manage my work”** to ask for it. Android groups committed opportunities, active weekly goals, and work-list tasks, then suggests non-overlapping next actions around your calendar and tracked blocks. Considering opportunities stay available for a decision. On Mac the manager shows priorities from the attached phone plan plus the Mac work list. Say **“Start my next task”**, then **“Confirm focus”** to run a focus timer on Mac.
- Say **“Plan this: build a small demo, then apply for internships.”** You can also say **“Plan this”** and dictate on the next turn. Review the draft and save one action per line to add it to your workload. On Mac, press **Option–P** while Juno is running, click **Plan from screen**, or say **“Plan from screen.”** Drag over the event or text to read it on-device. Say **“Add this to my schedule”** to create a calendar draft from the selected event, then confirm the name, date and time before saving. If a time is missing, Juno asks for it. macOS may request screen capture permission.
- On Mac, say **“Update my plan”** and dictate your tasks. Juno reads the draft back. Say **“Save plan”** to add the tasks to your Mac work list, **“Save and share plan”** to also update your linked plan, or **“Cancel plan”** to discard the draft. Say **“Review plan”** to open the editor.
- On Macs with Apple Intelligence available, Juno uses the on-device model to understand conversational requests for plans, schedules, notes, focus, Dhun, and supported Mac actions. It reads back a new plan draft before saving. Voice matching and approval for Mac Shortcuts still apply.
- Ask Juno to add an appointment to your Mac calendar, including its title, day, and time. It reads back the event and duration before asking you to confirm. Confirmed events go to your default macOS calendar.
- On Mac, say **“Remind me to rehearse tomorrow at 6 PM”**. Juno reads back the title and time. Say **“Save the reminder”** to add an alert to your default Calendar, or **“Cancel”** to discard it. Calendar delivers the alert. **“Remember this”** saves a voice note for later lookup.
- Ask Juno to plan around a hackathon. It asks for the event and cutoff before proposing prep. You can ask it to open LinkedIn Saved Posts, then open the post you want and ask Juno to read the screen. Select the relevant text and review the draft. With Calendar access, Juno looks for a 30-minute prep slot before the cutoff. Ask it to book the proposed slot and confirm before anything is added to Calendar.
- On macOS 14 or later, open an individual LinkedIn post in a supported browser and expand its details. Say **“Juno”**, then **“Read this post and fit it into my schedule.”** With Screen Recording permission, Juno reads that browser window on-device and uses Apple Intelligence to extract the cutoff. It asks about missing deadline details and reads out a suggested prep slot when Calendar access and availability allow. Say **“Book that prep slot”** and confirm the readback to add it to Calendar.
- While Juno is replying in an active conversation, say **“Juno”** or **“wait”** to pause it. Once the orb returns to Listening, say your next request. Interruption detection runs on-device and leaves voice checks in place for the next request.

- **Paste a post** is a local alternative to screen capture. Paste the hackathon announcement and supply the year if you verified it separately. If the post omits only the year, Juno keeps the rest of the cutoff and asks you for the year.
- With Dhun desktop 0.6.7 or later installed on your Mac, say **“Play Kesariya by Arijit Singh on Dhun.”** Juno opens Dhun with the song title. Dhun searches for it and plays the first result.
- On Mac, say **“Register this person”** or open **Voice setup → Owner voice → People**. Read the [People guide](#people-on-mac) before enrollment.
- Link the same private handoff file under **Connect phone / laptop** on Android and **Connect phone** on Mac. On Android, **Update linked plan** shares your planner and Android work list. On Mac, **Save and share** in a plan draft or **Share Mac work list** under **Connect phone** writes the Mac list alongside it. On Android, **Refresh linked plan** brings the Mac tasks into **Workload manager**. Each device keeps its own work list editable there.

- Choose **Scan image** under **Today → Planning** on Android or in the Mac sidebar. Pick a photo or screenshot, review the recognized text, and save the lines you want in **Work list**. Android has English and Hindi text scanning. Mac uses the text-recognition languages available through Apple Vision. The image is processed on your device.
- For casual Hindi on Android and Mac, try **“आज क्या करना है?”**, **“हफ़्ते का प्लान बताओ”**, or **“फोकस शुरू करो”**. The assistant replies in Hindi for those requests. The work list also accepts typed Hinglish such as **“Report bhejni hai aur bag pack karna hai, yeh list mein daal do.”** Review the draft before saving. Spoken Hindi and Hinglish still depend on what the device’s speech recognizer understands.
- In **Desk settings → Voice setup** on Android, enter your preferred name and choose **Enroll my voice**. Record three samples to turn on local speaker matching for English. The app saves voice embeddings on the phone and discards the audio. Select **हिन्दी (भारत)** and confirm phone speech to use Hindi on Android. This pauses owner matching and keeps your enrollment saved for English. Typed input remains available. Voice matching can accept recordings and should not be used as device authentication.
- On Android or Mac, choose **हिन्दी (भारत)** in **Voice setup** and try **“आज मुझे प्रोजेक्ट रिपोर्ट भेजनी है, और बैग तैयार करना है।”** The assistant splits the dictation into editable lines for you to review and save in **Work list**. Android and Mac use an installed Hindi voice for Hindi responses. Mac owner matching with Hindi requires on-device recognition for that language on your Mac. Work lists are stored on the device where you save them.
- Starting with 0.8.2, Android and Mac check GitHub when opened or brought back to the foreground. A newer release shows an **Update available** banner on Android Today or in the Mac assistant. **Download update** opens the APK or ZIP in your browser so you can install it.
- On Android, **Today** brings together the assistant, focus targets, and planning. Tap either focus card for your target history. **Desk settings** in the top right opens voice setup, assistant preferences, remote laptop, and calendar alerts.
- Say **“Start my day”** or tap it on Today for your next busy calendar block, nearest deadline, focus progress, and a suggested prep session. Say **“Start focus”** or **“Start hackathon mode”**, then **“Confirm focus”** to start a timer.
- Enable **Calendar conflict alerts** in Desk settings to get Android notifications for upcoming tracked blocks that collide with calendar events. Android controls when background checks run. **Review replacement times** proposes up to two available slots, with an option to shorten the session before saving. Existing Calendar events are edited in your calendar app.
- Say **“Save the next step for Portfolio: Draft the case study”** or use **Save where I left off** on a goal or opportunity. The editor accepts a project link. After sharing the plan, say **“Continue my portfolio”** on either device to bring back that step.
- Share a link to **Juno** from Android's Share menu. Save separate registration, event, and submission dates, with optional times and time zones.
- Open **Today** for a prep step sized to your available time and energy. Run a timer, log the time, and mark a step complete. Completed sessions refine future estimates for the same task type.
- Tap **Plan my day** on Today or say **“What should I do today?”**. Juno uses your committed opportunities, weekly goal, energy check-in, and available hours to suggest focus blocks. Allow calendar access to check for conflicts. Review each block in your calendar app before saving it.
- Use **Plan the next 7 days** or ask **“Plan my week”** to see deadlines and suggested prep blocks for up to two committed opportunities and one weekly goal. The weekly review shows completed actions and logged sessions.
- Under **Today → Targets and progress**, set a focus-minutes target for today and another for the week. Try **“Set a daily target of thirty minutes.”** The app keeps each dated target alongside logged minutes, attainment, steps finished during sessions, and blocks marked done. Sessions count in the period when they finish. Weeks run Monday through Sunday.
- From a plan, choose **Track or review block**. **Tracked focus blocks** lets you start a timer, mark a block done, or move it. Ask **“Plan my day”** and then **“Move that to tomorrow,” “I only have twenty minutes,”** or **“I’m too tired for that.”** The assistant checks your calendar, availability, and cutoff before asking you to confirm a change. A confirmed move updates the app’s tracked block. Calendar events you already saved can be adjusted in your calendar app.
- Say **“Protect Saturday”** to keep the next Saturday free of new suggestions, then confirm. Say **“Unprotect Saturday”** to restore that day. **“My hackathon deadline moved to Thursday”** opens a date review and then checks what prep still fits.
- **Weekly review** suggests a focus target from the last two full weeks of logged time. If multiple evening focus blocks were left open last week, it recommends trying earlier hours. You choose whether to adopt the next week’s target.
- In **Saved**, enable deadline notifications for committed opportunities. The app schedules reminders around 24 and 3 hours before a date and opens the item's prep checklist when tapped. Android battery settings can delay delivery.
- In **Opportunity radar**, follow chosen RSS or Atom feeds, filter by topic or format, or watch a short excerpt of an HTTPS page. Review a flagged change against the source page. Dates are saved from your own confirmation.
- In **Goals**, define a long-term outcome, a monthly milestone, and a weekly action. Say **“Set a goal to finish my portfolio”** to open a draft. Start with a template for a hackathon, portfolio, or learning goal, or write your own.
- In **Check-in**, optionally record mood, energy, and a note. You can review, edit, or delete past entries.
- In **Today → Talk to Juno**, tap **Speak**, allow microphone access if prompted, and wait for **Listening… speak now**. Try “What’s due?”, “Plan my week”, or “I have twenty minutes and low energy.” The assistant reads from your local planner. Voice input uses on-device recognition when available. If you choose your phone’s speech service, it may use the internet. Spoken replies use an installed offline English voice. If speech recognition is unavailable, use your keyboard’s microphone or type in the same panel.
- Tap **Start hands-free** for follow-up turns while the assistant is open. It waits until its answer finishes speaking before listening again. **Stop hands-free**, closing the panel, leaving the app, or a speech timeout ends the session. Devices that only offer a separate phone speech screen can still use one-turn voice input.
- Open **Desk settings → Voice setup** to select your English locale, add names or terms to help recognition, and try a sample without running the command. Enable **Start listening when I open the assistant** if you want the mic to start as soon as the assistant panel opens. An optional “Hey Juno” at the beginning of a command works while listening.
- On Android and Mac, say **“Remember this: DevFest registration opens Friday”** or **“Note kar lo: DevFest registration Friday se hai.”** Say **“Find notes about DevFest”** or **“Note dhundo DevFest”** to filter saved notes. On Mac, say **“Read my notes about DevFest”** or **“Note padho DevFest”** to hear up to two matching notes. On Android you can edit or delete notes and say **“Save that”** to save the previous answer.
- To sync voice notes, choose **Link sync folder** under **Saved → Voice notes** on Android and **Voice notes** in the Mac sidebar. Select the same private folder on both devices using a folder-sync service that exposes a writable folder in Android’s folder picker and Finder. Notes sync when you save or look them up, as soon as the service delivers the files. Existing notes are included. Each device writes its own file with readable note text, so keep the folder private. The folder does not contain voice recordings or the voice-matching profile. If sync is unavailable, the app can still show saved and cached notes.
- Once research is connected, try **“Research this hackathon: [name or URL]. Verify the deadline and estimate how much prep I need.”** The assistant searches the web, reads back its conclusion, and shows clickable sources. You can save the answer, choose a source for an opportunity draft, or check your calendar. Calendar checks stay on the phone. Review the organizer’s deadline before saving it.
- Say **“I found a hackathon I might enter.”** Paste the organizer link in the assistant or share it to Juno later. Review the draft and its first prep step. With research connected, **Research deadline and prep** can look up a cutoff and offer it for review before you choose which date field to fill.

## Decide what to pursue

- Open **Saved → Compare opportunities** and select up to five, or ask **“Which hackathon should I pick?”** The app ranks saved eligibility, goal and topic matches, calendar fit, and remaining prep. It flags tentative recommendations and conflicts. Use **Research official rules and dates** to look up the selected organizer links, then review the organizer's confirmed details before updating the saved record.
- In an opportunity's **Edit** screen, enter eligibility, topics, an optional prep estimate, and the event duration if known. Mark the organizer's rules and dates checked once you confirm them. The schedule reads up to seven days of visible calendars and uses your available hours. A calendar match still depends on accurate saved dates and duration.
- Open **Today → Deadline rescue** or say **“I missed a prep session.”** It can move remaining work, suggest a shorter plan that keeps all checklist steps, or suggest passing. **Track this prep plan** keeps the proposed slots in the app. A past slot with no matching logged prep or checklist progress is flagged on Today. **Review in calendar** lets you save a suggested block as an event separately.
- Say **“Weeknights are busy”** or **“I want to practice pitching”** to remember a preference. Open **Saved → Assistant preferences** to edit or remove topics and unavailable times. The app uses these settings locally for rankings and prep suggestions.

The app stores entries on your device and requires no account or model API. Calendar blocks use your phone's local time and use the day before a cutoff when its exact time is unknown. Radar requests the source URLs you add and checks them approximately every six hours, subject to Android scheduling. It compares text around a phrase on static pages. Feed format filters use words in the title or description.

## Phone and laptop

On Android, open **Remote laptop** for two ways to use your Mac:

- **Control Mac** opens your Mac screen in AVNC over your Tailscale connection.
- **Send a Mac job** queues a plan brief or opens Calculator, Calendar, Notes, or Reminders. Choose **Send now** or **Schedule** and check the result under **View Mac jobs**. You can also say **“Open Calculator on my Mac”** in the Android assistant and review the job before sending it. The paired Mac must be reachable over your private network to accept the job. Accepted jobs run when Juno is open and the Mac is awake.

1. In Android, go to **Desk settings → Connect phone / laptop → Export handoff file**. Optional mood and energy notes are excluded by default.
2. Save the JSON to a shared location you control. Choose **Link a shared handoff** on Android and **Connect phone → Choose shared plan** in Juno on Mac. They use the file for opportunities, goals, tracked blocks, focus targets, and progress. Ask the Mac assistant **“Show my prep plan”** or **“Review my progress.”**
3. To edit the shared plan on your laptop, open the file in the desktop companion and choose **Save changes**. Tap **Refresh linked plan** on Android for laptop edits. To share Android changes back, tap **Update linked plan** when the document provider grants write access. For providers that only grant read access, export a new copy.

Refresh and update are explicit actions. Imports keep the newer version of each item and preserve local items absent from the file. Deletions are local and may reappear if imported from an older file. A handoff file is readable JSON, so keep it private. Enable mood transfer only when you want to share those notes. An update preserves mood notes already in the shared file even if you leave mood transfer off.

## Talk to Juno on your Mac

Juno’s blue energy core lights up after the wake phrase and shows **Listening**, **Thinking**, or **Speaking** during the session. The sidebar keeps **Start my day**, **Week schedule**, and **Voice notes** together. The orb follows the macOS Reduce Motion setting.

1. Extract the Mac ZIP and move **Juno.app** to Applications. Open it and choose **Voice setup → Test my voice**. macOS will ask for microphone and speech recognition permissions. Choose the English locale that understands you and add names or phrases if needed. The app prefers on-device speech. Apple’s online recognizer is optional.
2. Start a session and try **“Open Calendar,” “Show Downloads,” “Search for hackathons,” “Remember this: rehearse Friday,”** or **“Set a timer for five minutes.”** Say **“Stop listening”** to end. The assistant also stops listening when its window closes or the app loses focus. Voice notes are stored locally on the device where you spoke.
   On the Mac, say **“Close Chrome”** or **“Quit Calculator”** to request a normal quit of the entire named app. Say **“Confirm close”** within 30 seconds or **“Cancel”**. The same sequence works in the main assistant’s text field. Save prompts can keep the app open. This uses no screen capture and never force-quits.
3. For your own workflows, create shortcuts in the macOS Shortcuts app and list their exact names in **Voice setup**. Say **“Run shortcut Focus Mode,”** then **“Confirm shortcut.”** The assistant checks the allowed list and asks for macOS device authentication before running it. [Apple Local Authentication](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication)

Say **“Plan my day”** or click **Start my day** in the Mac assistant to summarize the rest of today and find 30 minutes of free focus time between 9 AM and 9 PM. Say **“Plan my week”** for a seven-day overview. Click **Week schedule** to list upcoming calendar events and **Focus progress** to read your linked targets. Grant Calendar access when prompted. When a shared plan is attached, the brief also reads upcoming prep from the file and considers its tracked blocks when looking for free time.

**Start my day** adds weekly target progress and flags conflicts. In **Voice setup → Focus routine**, optionally choose a project folder and one approved Shortcut. Say **“Start focus”** or **“Start hackathon mode,”** then **“Confirm focus.”** Juno brings up the next step, starts a 25-minute timer, and opens the configured project folder. A configured Shortcut requires device authentication. Say **“Finish focus”** to stop and log early. With a writable attached handoff, logged time counts toward the shared target after refresh on Android. If the file is unavailable, say **“Retry focus log”** after restoring access.

### Match your voice on Mac

Run `install-voice-matching.command` from the Mac download. It requires Python 3.9–3.14 and downloads the local model and its runtime. Then choose **Voice setup → Owner voice → Enroll voice**, authenticate, and speak one sentence during each of three eight-second countdowns. Wait for the fourth prompt and say a new sentence to verify. Keep Juno in front throughout. Choose **Capture my face** for an optional face check, or use **Add or update my face** later. The face template stays on your Mac and is excluded from voice transfers. Replacing the owner voice clears its previous face template. With enrollment active, spoken commands are checked on the Mac and require an on-device speech language. The app stores the three voice embeddings locally. Audio is processed in memory. Voice matching can make mistakes and can be fooled by recordings. Shortcuts still require device authentication. You can remove the profile from **Owner voice** after authenticating. [Sherpa-ONNX speaker identification](https://k2-fsa.github.io/sherpa/onnx/speaker-identification/) · [CAM++ model source](https://github.com/modelscope/3D-Speaker)

### People on Mac

Run the current `install-voice-matching.command` once. It downloads CAM++, [YuNet](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet) and [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface). Enroll your own voice separately for owner commands.

1. Say **“Juno”**, then **“Register this person”** and authenticate on the Mac. The person enters their name, consents, speaks three sentences and chooses **Capture now** with only their face in view.
2. Say **“Do you recognize me?”** and choose **Check now**. Juno uses a camera image only on request. It greets someone by name only when both checks agree. Five local guests are supported. Remove a person under **Voice setup → Owner voice → People**.
3. Registration turns off unrestricted Any voice commands. Unknown speakers can greet Juno and ask the time or date. **“Let’s chat”** offers guest questions through Gemini with no prior chat attached. **“End chat”** stops it. Voice and face templates are stored locally, outside account sync. Juno does not save the original recordings or pictures.

This is experimental recognition. It can make mistakes and has no liveness test. A greeting does not authorize Mac actions. Use device authentication for sensitive work. Android currently supports owner voice only.

### Quick controls on Mac

Press **Option–Space** while Juno is running, click **Quick controls**, or say **“Open quick controls”** after Juno starts listening. Choose what to open, or press Escape to dismiss it. The menu offers desktop voice control, screen reading, event planning, the weekly schedule, and the work list. You can also say **“Open desktop voice control”** to open the Freefall-based companion.

Choose **Turn on quiet mode** from Quick controls or say **“Quiet mode”** for on-screen replies. Say **“Speak again”** to restore spoken replies. For **“Scroll down”**, Juno sends one Page Down to the app you were using before you woke Juno. This needs macOS Accessibility access and a window that handles Page Down. Say **“Scroll down in Juno”** to scroll its reply instead. Say **“Open”** followed by the name of an app in Applications.

Say **“Click the Show Details button”** to find a uniquely named, enabled button in the focused window of the app you were using. Juno names the button and app. Say **“Confirm button press”** or **“Cancel.”** This uses macOS Accessibility on your Mac. Sessions without a verified owner voice require Mac authentication for a press. The target preview is inspired by Freefall. [Freefall](https://github.com/walidboulanouar/freefall)

### Fit work before a fixed event

On Mac, click **Plan before an event**, enter when the meeting starts, and choose how long you want to study or work. Juno checks Calendar and your tracked focus blocks for a free slot on the same day. You can also say **“Find me 45 minutes to study before 6 PM tomorrow.”** Review the suggestion before adding the work block to Calendar.

### Set up “Juno” or “Hey Juno”

Enable **Listen for Juno while the app is open** in Juno’s **Voice setup** and save. Say **“Juno”** to wake the app from Standby, even with another app in front. **“Go to sleep”** and **“Goodbye”** end the current conversation and return it to Standby. Turning that setting off stops the main app’s wake detector. The optional login listener has separate controls.

#### Juno Listener

1. Install Juno.app in Applications. Enable **Allow a Vocal Shortcut to start listening** in Voice setup so Juno accepts the listening URL. Open the menu-bar waveform and choose **Background Listener… → Enable Listener at Login**. Approve the login item if macOS asks.
2. Choose **Quit Main App**. Allow microphone and speech access for **Juno Listener** when prompted. Its microphone menu reports readiness. Say **“Juno”** on an awake, unlocked Mac, pause for **“Hmm?”**, then ask the time. The listener stops capture before opening the containing app and remains idle while Juno runs.
3. The helper starts at login and only recognizes wake phrases on device. It stores its status, never recordings or transcripts. Anyone nearby can say the wake phrase. Owner voice matching is separate. A Mac in system sleep cannot run this listener.
4. From the microphone menu, pause the helper or quit it until next login. From the main app’s waveform menu, **Quit Completely and Disable Listener** unregisters the helper and quits the main app. Separately configured macOS Vocal Shortcuts can still open Juno. Disable those in Accessibility if you want them off too.

For phone jobs, private sync and Away Mode, close the dashboard and leave the main app running. Enable **Start Juno at login** in Away Mode for those services. The listener alone only launches Juno by voice.

#### Optional macOS Vocal Shortcut

1. In Juno’s **Voice setup**, enable **Allow a Vocal Shortcut to start listening** and save.
2. In the macOS **Shortcuts** app, create a shortcut named **Listen with Juno** with one **Open URLs** action pointing to `juno-mac://listen`. Run it once to test the app opens.
3. In **System Settings → Accessibility → Vocal Shortcuts**, choose that shortcut as the action and train the phrase **“Juno”** when macOS prompts you. Juno responds **“Hmm?”** after checking microphone permission, then starts listening for your request. Apple handles wake-phrase training on device. To reuse an existing launch shortcut, train “Juno” for that action. [Apple’s Vocal Shortcuts guide](https://support.apple.com/en-mt/guide/mac-help/mchlf4548bb6/27/mac/27)
4. For clicking controls, scrolling, and dictating into other apps, use [macOS Voice Control](https://support.apple.com/en-gb/guide/mac-help/mh40719/27/mac/27). Say **“Show numbers”** when you need to click something by voice.
   Say **“Open Voice Control settings”** in Juno to open Accessibility settings.

The ZIP is locally signed and has no Apple Developer ID notarization. If macOS blocks the downloaded copy, build it locally from this repository with Apple’s command-line tools: `sh desktop/mac/build-assistant.command`. The script prints the path to the locally built app.

## Control your laptop from Android

1. Install Tailscale on [Mac](https://tailscale.com/docs/install/mac) and [Android](https://tailscale.com/docs/install/android), then sign in to the same private Tailscale network. Install [AVNC from Google Play](https://play.google.com/store/apps/details?id=com.gaurav.avnc) on Android.
2. On Mac, open **System Settings → General → Sharing → Screen Sharing**. Set **Allow access for** to **Only these users** and select your Mac account. Leave **Anyone may request permission to control screen** and the legacy VNC password option off. Keep access on your private network, without forwarding the screen-sharing port on your router. See [Apple’s Screen Sharing guide](https://support.apple.com/guide/mac-help/mh11848/mac).
3. On Android, open **Desk settings → Remote laptop**, enter the Mac’s Tailscale IPv4 address or full `.ts.net` name, then tap **Control Mac**. Sign in to the Mac in AVNC if prompted. Juno stores the address on your phone and AVNC handles authentication.
4. Leave the Mac on, awake, and online. Disable Wi-Fi on your phone, confirm Tailscale is connected over mobile data, then open Finder from AVNC to test screen and input control.

## Away Mode over mobile data

On the paired Android phone, open **Remote laptop → Check Mac connection** to check the saved connection, app job availability and reported power status. This check does not send a job or change your route. Tap **Check Screen Sharing** to check the VNC greeting at the entered Tailscale IPv4 address without logging in. A successful check means the Mac answered. AVNC still handles sign-in. If the saved screen address differs from the Away Mode address, choose **Use paired Mac for screen control** to align them. Juno retries a timed-out connection check once and refreshes sync after network changes while the app is open.

1. Leave the Mac plugged in with its lid open. Connect Tailscale on both devices. In the Mac menu bar click the Juno waveform → **Away Mode** → **Turn on Away Mode**. Optionally select **Start Juno at login**. Wait for **ready** and note the IPv4 address.
2. On a paired phone open **Desk settings → Remote laptop**, enter that 100.x address and tap **Use Away Mode / check Mac**. The existing certificate pin and token verify the host. If unpaired, use Private account sync first. The Mac listens only on the Tailscale address while Away Mode is on.
3. Turn off phone Wi-Fi. Use **Send a Mac job** for a plan brief or to open Calculator, Calendar, Notes or Reminders. Use **View Mac jobs** to read results. **Control Mac** uses AVNC and requires Screen Sharing separately.
4. If delivery is unconfirmed you can allow one hour of retries. Keep the phone app open for retries and completion notices. Cancel retries under Remote laptop. Already delivered jobs remain on the Mac.
5. Turn off Away Mode from the same Mac menu to restore the previous LAN sync and idle preferences. Choose **Return to original pairing** on Android. If you first paired over Tailscale, pair again with the LAN code for LAN use.

In **Talk to Juno**, say “Scroll down on my Mac”, “Scroll up on my Mac”, “Next tab on my Mac”, “Previous tab on my Mac” or “Open Calculator on my Mac”. Away Mode sends these directly without another confirmation. Scrolling and tab changes require Accessibility for Juno. They target the active app, expire after 12 seconds and are never queued. Tab switching supports Safari, Chrome, Edge and Firefox. App launches use the normal job queue.

The display can turn off. Quitting Juno, manually sleeping, closing the lid or losing connectivity can interrupt access. Keep Tailscale connected. The sync host retries after failures. Do not forward router ports.

## Private account sync

On Mac, open **Connect phone → Private account sync → Start private sync**. On Android, open **Desk settings → Connect phone / laptop → Private account sync** and paste the Mac's pairing code. The code is an account credential. Keep it private.

Outside Away Mode, both devices use the same private Wi-Fi or LAN. Leave Juno open on the Mac. Android checks for changes while its app is open, including when you reopen it. The account syncs work lists, opportunities, goals, focus blocks, targets and completed sessions. Mood check-ins, notes, voice profiles and API keys remain outside account sync. There is no model API in this connection. The Mac runs the host using Python 3 and the system OpenSSL. If the Mac's LAN address changes, restart private sync and pair with its new code.

On a paired Android phone, open **Private account sync → Ask Mac to prepare my plan**, or tell the phone assistant **“Ask my Mac to prepare my plan.”** The Mac can prepare a brief from the latest synced workload while you’re away from its keyboard. Keep the Mac awake with Juno and private sync running. The phone needs private network access to the paired Mac.

For a later run, open **Private account sync → Mac scheduled jobs** or say **“Schedule a Mac plan brief.”** Pick a time and return to **Mac scheduled jobs** to read the result. Jobs due during sleep run when the Mac wakes and the sync host is running.

On Mac, open **Scheduled jobs** to queue a plan brief or enter a Gemini research question. Connect and test your key using **Gemini setup** before scheduling research. The scheduled research sends the question you entered to Gemini.

Use **Sleep Juno** to pause the conversation. Click **Wake Juno** or say **“Juno”** if wake by name is enabled. Scheduled jobs still run while the assistant is sleeping. Turn on **Keep this Mac available while Juno is open** in **Scheduled jobs** to prevent idle system sleep while allowing the display to turn off.

For closed-lid operation on a MacBook, connect power, an external display, and an external keyboard and mouse. Confirm macOS stays awake after you close the lid. Otherwise, leave the lid open and let the display turn off while Juno works. See [Apple’s external display guidance](https://support.apple.com/en-us/102501).

To try waking the sleeping Mac from Android, sync once while the Mac is awake. Open **Private account sync → Wake my Mac** or say **“Wake my Mac”** on your paired phone while it is on the same local network. Android sends a Wake-on-LAN packet and checks for the authenticated Juno service before opening the job list. Wake depends on your Mac, network hardware, connection and macOS **Wake for network access** setting. [Apple’s wake settings](https://support.apple.com/guide/mac-help/share-your-mac-resources-when-its-in-sleep-mh27905/mac)

## Web research and brainstorming

Say **“Look up the official COSMOTHON registration deadline”** or **“Help me brainstorm a demo.”** With Gemini connected, Juno handles these requests in the normal assistant. Web answers show sources from Google Search. On Mac, open **Voice setup → Gemini setup**. On Android, open **Talk to Juno → Gemini setup**. Enter your [Google AI Studio API key](https://aistudio.google.com/apikey) on each device you want to connect. It stays in Keychain or Android Keystore-backed storage and can be removed from the same screen.

Those requests send only what you say or type to Google. Juno keeps your saved plans, work lists, notes, calendar and audio out of Gemini requests. The app still handles commands like **“Add this to my plan”** and **“Remember this”** locally. Google's unpaid tier may use submitted text and replies to improve its services. [Gemini API terms](https://ai.google.dev/gemini-api/terms#data-use-unpaid)

## Web research setup

Hands-free voice and notes work separately from web research. To enable web research, run the private server included in the desktop ZIP (or `desktop/research_server.py` from the repository). It requires Python 3.9+ and an [OpenAI API key](https://developers.openai.com/api/docs/quickstart) with API usage enabled.

1. From the extracted ZIP folder, run `python3 research_server.py --interactive`. Enter the API key at the hidden prompt. Copy the separate phone access token printed in Terminal. Keep the server running.
2. Make the server available to your phone over private HTTPS. If both devices already use Tailscale, one option is [Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve). In another Terminal window, run `tailscale serve 8765` and keep it running. Use the HTTPS address it prints, with `/research` appended. This is a private tailnet service.
3. In Android, open **Today → Talk to Juno → Research setup**, then enter that full HTTPS address and the phone access token. Ask **“Research…”** or **“Look up…”** to start a web search.

The OpenAI API key stays on the server. The Android app encrypts its separate access token. It sends the research text and relevant recent web context only, without attaching calendar events, mood entries, local notes, or audio. OpenAI API calls can incur separate usage charges. For unattended server use, supply `OPENAI_API_KEY` and a random `DESK_RESEARCH_TOKEN` through the server’s environment. `DESK_RESEARCH_MODEL` can override the default web-search model.

## Build

Use JDK 17 and the Android 35 SDK. The Android build downloads pinned voice dependencies into the build directory using `sh`, `curl`, `shasum`, and `tar`. The APK includes the offline models. [Sherpa-ONNX](https://github.com/k2-fsa/sherpa-onnx) · [CAM++](https://github.com/modelscope/3D-Speaker) · [Moonshine](https://github.com/moonshine-ai/moonshine) Open this directory in Android Studio, or use the included Gradle wrapper:

```sh
./gradlew :app:assembleDebug :app:lintDebug
```

The debug APK is at `app/build/outputs/apk/debug/app-debug.apk`. Install it on an Android 8.0 or later device with `adb install -r app/build/outputs/apk/debug/app-debug.apk`.
