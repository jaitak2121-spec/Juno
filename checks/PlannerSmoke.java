package app.opportunitydesk;

import java.time.Instant;
import java.time.ZonedDateTime;
import java.util.List;

public final class PlannerSmoke {
    public static void main(String[] arguments) {
        var now = ZonedDateTime.parse("2026-11-30T09:00:30+05:30[Asia/Kolkata]");
        var start = now.toLocalDate().atTime(9, 30).atZone(now.getZone());
        var busy = List.of(new Planner.Busy(now.toInstant(), start.toInstant()));
        var step = new Planner.Step("Draft the application", 20);
        var requests = List.of(
            new Planner.Request("first", "First", step, start.plusMinutes(20).toInstant()),
            new Planner.Request("second", "Second", step, start.plusMinutes(30).toInstant()),
            new Planner.Request("goal", "Goal", step, null));
        var plan = Planner.week(now, requests, busy);
        check(start.equals(plan.get(0).start()), "cutoff equality or busy interval");
        check(plan.get(1).start() == null, "overlapping task crossed its cutoff");
        check(start.plusMinutes(30).equals(plan.get(2).start()), "work blocks overlap");
        check(Planner.firstSlotBefore(now, Instant.EPOCH, 20, busy) == null, "past cutoff offered");
        var today = Planner.today(now, requests, busy, Planner.Hours.DEFAULT);
        check(today.equals(plan), "daily blocks respect calendar conflicts and cutoffs");
        var late = now.withHour(20).withMinute(50);
        check(Planner.today(late, requests, List.of(), Planner.Hours.DEFAULT).get(2).start() == null,
            "daily plan must not propose tomorrow");
        check(Planner.fit(step, 30, 2).minutes() == 15, "low-energy step does not fit");
        check(Planner.fit(step, 10, 4).minutes() == 10, "short window does not fit");
        var prep = AssistantCommand.parse("I have twenty minutes and low energy.");
        check(prep.kind() == AssistantCommand.Kind.NEXT && prep.minutes() == 20 && prep.energy() == 2, "spoken prep request");
        var checkIn = AssistantCommand.parse("Log mood three energy two");
        check(checkIn.kind() == AssistantCommand.Kind.CHECK_IN && checkIn.mood() == 3 && checkIn.energy() == 2, "spoken check-in");
        check(AssistantCommand.parse("What’s due?").kind() == AssistantCommand.Kind.DEADLINES, "nearest deadline request");
        check(AssistantCommand.research("Could you look up COSMOTHON eligibility"), "natural web request");
        check(!AssistantCommand.research("Remember this: research COSMOTHON"), "note stays local");
        check(AssistantCommand.parse("Plan my week").kind() == AssistantCommand.Kind.WEEK, "weekly plan request");
        check(AssistantCommand.parse("Hey, bro, what should I do today?").kind() == AssistantCommand.Kind.TODAY, "daily plan request");
        check(AssistantCommand.parse("Juno, what should I do today?").kind() == AssistantCommand.Kind.TODAY, "bare Juno prefix");
        check(CasualHindi.command("हे जूनो, आज क्या करना है?").equals("plan my day"), "Devanagari greeting");
        check(AssistantCommand.parse("Hey Juno, what should I do today?").kind() == AssistantCommand.Kind.TODAY, "Juno command prefix");
        check(CasualHindi.command("Hey Juno, आज क्या करना है?").equals("plan my day"), "Juno Hindi command prefix");
        check(AssistantCommand.goalText("Hey, bro, set a goal to publish my portfolio").equals("publish my portfolio"), "voice goal draft");
        check(CasualHindi.command("Hey, bro, आज क्या करना है भाई?").equals("plan my day"), "casual Hindi day");
        check(CasualHindi.command("अच्छा, week ka plan batao").equals("plan my week"), "casual Hinglish week");
        check(CasualHindi.command("हाँ, फोकस शुरू करो।").equals("confirm focus") && CasualHindi.command("हाँ").isEmpty(),
            "focus needs an explicit confirmation");
        check(WorkList.draft("Aaj mujhe report bhejni hai aur bag pack karna hai, yeh list mein daal do.")
            .equals("report bhejni hai\nbag pack karna hai"), "casual work list strips both request phrases");
        check(AssistantCommand.capture("I found a hackathon I might enter").detail().isEmpty(), "capture without a name");
        check(AssistantCommand.capture("Hey, bro, I found a scholarship: Future Fellows").type().equals("Scholarship"), "voice capture type");
        check(AssistantCommand.protectedDay("protect saturday", now.toLocalDate()).equals(now.toLocalDate().plusDays(5)), "protected day");
        check(AssistantCommand.deadlineChange("My hackathon deadline moved to Thursday", now.toLocalDate())
            .date().equals(now.toLocalDate().plusDays(3)), "follow-up deadline date");
        check(AssistantCommand.parse("I missed a session. Replan my week.").kind() == AssistantCommand.Kind.RESCUE, "replan request");
        check(AssistantCommand.targetDraft("Set a weekly target of 300 minutes").equals(
            new AssistantCommand.TargetDraft(true, 300)), "weekly target keeps its full duration");
        check(AssistantCommand.parse("Hey, bro, start my day").kind() == AssistantCommand.Kind.MORNING, "morning routine");
        check(AssistantCommand.parse("Start hackathon mode").kind() == AssistantCommand.Kind.FOCUS, "focus routine");
        check(AssistantCommand.parse("Check calendar conflicts").kind() == AssistantCommand.Kind.CONFLICTS, "conflict review");
        check(AssistantCommand.resumeProject("Continue my Portfolio.").equals("Portfolio"), "resume command");
        check(AssistantCommand.resumeNote("Save the next step for Portfolio: Draft an outline").detail().equals("Draft an outline"),
            "save a resumption note");
        var replacements = Planner.alternatives(now, start.plusHours(2).toInstant(), 20, busy, Planner.Hours.DEFAULT);
        check(replacements.size() == 2 && replacements.get(0).equals(start)
            && !replacements.get(1).isBefore(start.plusMinutes(20)), "distinct checked replacement blocks");
        var week = Progress.period(now.toLocalDate().plusDays(6), now.getZone(), true);
        check(week.start().equals(now.toLocalDate()) && week.contains(week.from()) && !week.contains(week.until()),
            "weekly target starts Monday and excludes the next week");
        var dst = Progress.period(java.time.LocalDate.of(2026, 3, 8), java.time.ZoneId.of("America/New_York"), false);
        check(dst.until() - dst.from() == 23 * 60 * 60 * 1000L, "daily target uses calendar days across clock changes");
        check(Progress.percent(2700, 60) == 75 && Progress.percent(4500, 60) == 125, "target attainment");
        check(AssistantCommand.parse("Connect to my laptop").kind() == AssistantCommand.Kind.REMOTE, "explicit remote laptop request");
        check(AssistantCommand.parse("What is due on my laptop?").kind() == AssistantCommand.Kind.DEADLINES, "mentioning laptop does not trigger remote access");
        check(AssistantCommand.noteText("Remember this: test my pitch").equals("test my pitch"), "explicit note capture");
        check(AssistantCommand.noteText("Hey, bro, note kar lo: DevFest demo on Friday").equals("DevFest demo on Friday"), "Hinglish note preserves its text");
        check(AssistantCommand.noteQuery("Search my notes for DevFest registration?").equals("DevFest registration"), "local notes take precedence over web search");
        check(AssistantCommand.noteQuery("नोट ढूँढो: पंजीकरण।").equals("पंजीकरण"), "Hindi note search");
        check(AssistantCommand.noteQuery("Show my notes").isEmpty(), "open all notes");
        check(AssistantCommand.noteQuery("Search my notes for?").isEmpty(), "empty local search stays local");
        check(AssistantCommand.noteQuery("Search for DevFest") == null, "browser search is a different command");
        check(AssistantCommand.noteMatches("DevFest: confirm registration", "REGISTRATION devfest")
            && !AssistantCommand.noteMatches("DevFest: write the pitch", "devfest registration"), "all note search terms match");
        check(WorkList.planDraft("Hey, bro, plan this: build a demo, then apply for internships. Then make one contribution.")
            .equals("build a demo\napply for internships\nmake one contribution"), "spoken plan drafts preserve the action order");
        check(WorkList.startPlan("Plan this.") && WorkList.planDraft("Build a demo; apply for internships", true)
            .equals("Build a demo\napply for internships"), "follow-up dictation becomes a plan draft");
        check(Workload.command("Hey, bro, manage my work"), "spoken workload command");
        var tasks = List.of(new Workload.Item(requests.get(2), true, false, false),
            new Workload.Item(requests.get(1), false, false, false), new Workload.Item(requests.get(0), false, false, false));
        var queue = Workload.plan(now, tasks, busy, Planner.Hours.DEFAULT);
        check(queue.get(0).item().request().id().equals("first") && queue.get(0).start().equals(start)
            && queue.get(1).status() == Workload.Status.NO_SLOT && queue.get(2).start().equals(start.plusMinutes(30)),
            "workload prioritizes cutoffs and carries overflow without double-booking");
        var tracked = new Workload.Item(requests.get(0), false, false, true);
        var noCalendar = Workload.plan(now, List.of(tracked, tasks.get(0)), null, Planner.Hours.DEFAULT);
        check(noCalendar.get(0).status() == Workload.Status.ALREADY_TRACKED
            && noCalendar.get(1).status() == Workload.Status.UNCHECKED, "tracked work is not rescheduled and missing calendar is explicit");
        check(AssistantCommand.savePrevious("Save that."), "save previous answer");
        check(AssistantCommand.noteText("I think I might remember this").isEmpty(), "casual speech is not a note");
        check(AssistantCommand.research("Research the hackathon eligibility"), "explicit research");
        check(!AssistantCommand.research("Read my private notes"), "unsupported text does not go to research");
        check(AssistantCommand.withoutGreeting("Hey, bro, remember this: prepare a pitch").equals("remember this: prepare a pitch"), "foreground spoken greeting");
        check(AssistantCommand.parse("Hey, bro, what is due?").kind() == AssistantCommand.Kind.DEADLINES, "greeting before planner command");
        check(AssistantCommand.parse("Which hackathon should I pick?").kind() == AssistantCommand.Kind.COMPARE, "voice comparison");
        check(AssistantCommand.parse("I missed a prep session").kind() == AssistantCommand.Kind.RESCUE, "voice rescue");
        check(OpportunityAdvice.preference("Weeknights are busy").weeknightsBusy(), "remember weeknights");
        check(OpportunityAdvice.preference("I want more opportunities where I can practice pitching").topic().equals("pitching"), "remember topic");
        check(OpportunityAdvice.matches("Design and pitches", "pitching, machine learning", "").equals(List.of("pitching")), "topic matching");
        adviceChecks(now.withHour(9).withMinute(0).withSecond(0));
        System.out.println("Planner and assistant checks passed.");
    }

    private static void check(boolean condition, String reason) {
        if (!condition) throw new AssertionError(reason);
    }

    private static void adviceChecks(ZonedDateTime now) {
        var tasks = List.of(
            new OpportunityAdvice.Task(0, new Planner.Step("Eligibility", 20)),
            new OpportunityAdvice.Task(1, new Planner.Step("Idea", 30)),
            new OpportunityAdvice.Task(2, new Planner.Step("Draft", 25)),
            new OpportunityAdvice.Task(3, new Planner.Step("Submit", 20)));
        var hours = Planner.Hours.DEFAULT;
        var noEvents = List.<Planner.Busy>of();
        var feasible = new OpportunityAdvice.Candidate("1", "Pitch event", OpportunityAdvice.Eligibility.ELIGIBLE,
            List.of("pitching"), now.plusHours(3).toInstant(), false, false, true, null, false, tasks, false);
        var event = new Planner.Busy(now.plusHours(1).toInstant(), now.plusHours(2).toInstant());
        var conflict = new OpportunityAdvice.Candidate("2", "Conflicting event", OpportunityAdvice.Eligibility.ELIGIBLE,
            List.of("pitching"), now.plusHours(3).toInstant(), false, false, true, event, false, tasks, true);
        var ranks = OpportunityAdvice.rank(List.of(conflict, feasible), now, List.of(event), hours);
        check(ranks.get(0).candidate().id().equals("1") && ranks.get(1).fit() == OpportunityAdvice.Fit.CONFLICT, "calendar conflict ranks last");
        check(OpportunityAdvice.rank(List.of(feasible), now, null, hours).get(0).tentative(), "no calendar does not imply fit");
        check(OpportunityAdvice.rescue(feasible, now, noEvents, hours, true).kind() == OpportunityAdvice.RescueKind.RESCHEDULE, "replan missed prep");
        var tight = new OpportunityAdvice.Candidate("3", "Tight deadline", OpportunityAdvice.Eligibility.UNKNOWN,
            List.of(), now.plusMinutes(55).toInstant(), false, false, false, null, false, tasks, false);
        var shorter = OpportunityAdvice.rescue(tight, now, noEvents, hours, true);
        check(shorter.kind() == OpportunityAdvice.RescueKind.SHORTEN, "shorter prep fits");
        check(shorter.slots().get(0).task().step().label().equals("Eligibility")
            && shorter.slots().get(3).task().step().label().equals("Submit"), "keep essential steps");
        check(OpportunityAdvice.rescue(tight, now.plusMinutes(50), noEvents, hours, true).kind()
            == OpportunityAdvice.RescueKind.PASS, "too little prep time flags passing");
        var evening = now.withHour(18);
        check(Planner.firstSlotBefore(evening, evening.plusHours(2).toInstant(), 20, noEvents,
            new Planner.Hours(true, false)) == null, "avoid flagged weeknights");
    }
}
