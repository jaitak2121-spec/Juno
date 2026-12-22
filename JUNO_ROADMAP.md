# Juno release plan

Juno should work from a short conversation while the dashboard stays closed. Every action should end with a verifiable result, a specific question or an explanation of what blocked it.

## 0.12.0 baseline

- Mac and Android use Juno branding and retain the existing application IDs. The Mac listens for “Juno” or “Hey Juno” while running. The optional Juno Listener login item in 0.12.1 handles wake after the main app exits. Test login, handoff, pause, microphone denial and complete shutdown separately.
- Heart and Beta handle spoken replies locally when installed. Speech recognition still depends on the selected language. Quiet replies, a small Mac indicator, quick controls and the full workspace serve different situations.
- Mac People is experimental. A name requires a unique voice and face match. Recognition personalizes a greeting and never grants owner privileges. Guest templates stay on this Mac. Android has owner voice enrollment only.
- Plans, daily and weekly targets, workload, mood, notes, focus tracking, scheduled jobs, private account sync and Desktop Control each have distinct limits. The [guide](README.md) lists the controls and data boundaries. A screen-sharing connection alone does not test the job queue.

## Next release gates

Work through these in order. A check stays open until it passes on the target equipment.

### 1. Reliable everyday conversation

- [ ] Run ten wake trials each in quiet and background noise. Log missed wakes, false wakes and response time without recording speech. Repeat after sleep, Bluetooth changes and relaunch. Check that the small indicator appears and the dashboard stays closed.
- [ ] Interrupt a long answer, ask a follow-up, switch between English, Hindi and Hinglish mid-sentence, and stop by voice. Test automatic input language selection independently from Heart and Beta output. Keep quiet mode silent through errors.
- [ ] Test guest enrollment with two consenting people. Verify a mismatched face, two visible faces, camera denial, silence and removal all prevent a named greeting. Ensure an unknown speaker cannot see memory, approve a pending task or inherit a private chat. Measure false matches before adjusting thresholds.
- [ ] Add opt-in Android People with separate consent and local deletion, then test offline. Keep guest templates out of account sync. Add a visible, stoppable Android hands-free mode where the OS permits it.
- [ ] Make free usage predictable. Show local versus cloud handling before sending data, expose quota errors and avoid automatic paid fallbacks. Check that private screen text, biometric samples and saved plans never enter guest chat.

### 2. A planner that follows through

- [ ] Ask “I have a meeting at six and need to study first.” Preserve the fixed meeting, ask about missing duration, offer a free interval and verify the confirmed event by reading the calendar back. Propose alternatives on conflict.
- [ ] Try “Fit this hackathon into my week” with missing details, then a selected LinkedIn post. Ask which event, extract the source, time zone, deadline and deliverables, distinguish reference links from tasks, and propose prep blocks before submission. Test with an expired COSMOTHON fixture.
- [ ] Convert long-term goals into monthly milestones and weekly steps. Fit startup work, internship applications and contributions around classes. Offer lighter work after a low-energy check-in and ask before moving commitments.
- [ ] Mark a task complete by voice or tap, undo, reopen and compare both devices. Track planned and actual minutes separately from completed tasks. Show missed targets without double counting rescheduled work.
- [ ] Remember and correct a preference, retrieve a named plan, forget it, and verify deletion. Add conflict-aware note sync to the account so shared folders become optional.

### 3. Trustworthy desktop and remote work

- [ ] With a blank test window, open Calculator, scroll, select a named control and stop mid-action. Verify the screen after each step. Test Dhun playback and a reviewed Codex handoff. Keep a visible stop control and require confirmation for external or destructive actions.
- [ ] On Android mobile data, test Tailscale reachability, AVNC screen control and a spoken Mac job separately. Verify the target app actually opens. Repeat after 30 minutes idle, reconnection, duplicate delivery and token revocation.
- [ ] Schedule a safe job overnight. Check cancellation, failures, power loss, reboot recovery and exactly one completion receipt. Show whether the Mac is reachable, locked or unavailable. Queue only supported work with an expiry.
- [ ] Test display sleep, system sleep and closed-lid operation separately on supported hardware. Away Mode prevents idle sleep while running. Do not promise remote wake across the internet or bypass the lock screen.

### 4. Finish and distribution

- [ ] Match Mac and Android layouts for Today, Plans, People, Memory and device status. Test keyboard navigation, large type, reduced motion, dark mode and accessible labels.
- [ ] Verify update banners and clean installs on both devices. Check preserved plans, pairing and keychain access. Add notarized Mac packages, a production Android signing process and reproducible release checks.
