package ai.opencode.feature.session

import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import ai.rhobear.design.orb.RhoOrbWork
import android.app.Application
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class WorkingNowTests {
    private val start = Instant.ofEpochSecond(1_000)
    private fun after(seconds: Long) = start.plusSeconds(seconds)

    private fun call(name: String, vararg input: Pair<String, String>, status: OpenCodeToolCall.Status = OpenCodeToolCall.Status.Running) =
        OpenCodeToolCall(
            callID = name, messageID = "m", name = name, status = status,
            input = OpenCodeJSONValue.Object(input.associate { it.first to OpenCodeJSONValue.Str(it.second) }),
            output = emptyList(), metadata = emptyMap(),
        )

    private val thought = OpenCodeTranscriptItem.Reasoning("r", "one two  three", inProgress = true, startedAt = start)
    private fun item(call: OpenCodeToolCall) = OpenCodeTranscriptItem.Tool(call.callID, call)

    @Test
    fun aToolSaysWhatItDoesAndToWhat() {
        val said = listOf(
            call("read", "path" to "/home/me/notes.md"),
            call("webfetch", "url" to "https://www.example.com/a/b"),
            call("write", "path" to "docs/notes.md"),
            call("edit", "path" to "src/x.ts"),
            call("websearch", "query" to "best squat form"),
            call("grep", "pattern" to "TODO"),
            call("shell", "command" to "npm test\nnpm run build"),
            call("subagent", "agent" to "explore"),
            call("shell", "command" to "npm run build --workspace packages/app"),
            call("todowrite"),
        ).map(WorkingNow::title)
        assertEquals(
            listOf(
                "Reading notes.md", "Reading example.com", "Writing notes.md", "Editing x.ts", "Searching for “best squat form”",
                "Searching for “TODO”", "Running npm test", "Asking explore",
                "Running npm run build --wor…", "Todowrite",
            ),
            said,
        )
        // Its input still arriving: a piece of JSON.
        val writing = call("write").copy(status = OpenCodeToolCall.Status.Streaming, input = OpenCodeJSONValue.Str("{\"path\": \"/a/notes.md\", \"content\": \"# Kn"))
        assertEquals("Writing notes.md", WorkingNow.title(writing))
    }

    @Test
    fun theLastThingOfTheTurnIsWhatHappensNow() {
        val prompt = OpenCodeTranscriptItem.UserText("u", "hi")
        val done = item(call("read", "path" to "a.md", status = OpenCodeToolCall.Status.Completed))
        val answer = OpenCodeTranscriptItem.AssistantMarkdown("t", "Hello", inProgress = true)
        assertEquals(WorkingNow.Waiting, WorkingNow.of(emptyList()))
        assertEquals("an old turn says nothing about this one", WorkingNow.Waiting, WorkingNow.of(listOf(answer, prompt)))
        assertEquals(WorkingNow.Waiting, WorkingNow.of(listOf(prompt, done)))
        assertEquals(WorkingNow.Thinking(thought, 3), WorkingNow.of(listOf(prompt, done, thought)))
        assertEquals(WorkingNow.Answering(5), WorkingNow.of(listOf(prompt, thought.copy(inProgress = false), answer)))
        val ls = item(call("shell", "command" to "ls"))
        assertEquals(WorkingNow.Using("Running ls", ls.id), WorkingNow.of(listOf(prompt, ls, done)))
    }

    @Test
    fun ourOrbShowsWhatTheTurnDoes() {
        fun orb(what: WorkingNow?, phase: WorkingActivity.Phase = WorkingActivity.Phase.running, needsInput: Boolean = false) =
            WorkingActivity(phase = phase, needsInput = needsInput, arrival = what?.let { WorkingArrival(it, 0.0, true) }).orb
        fun running(name: String) = WorkingNow.of(listOf(item(call(name, "path" to "a.md"))))
        assertEquals(RhoOrbWork.Thinking, orb(null))
        assertEquals(RhoOrbWork.Thinking, orb(WorkingNow.Waiting))
        assertEquals(RhoOrbWork.Thinking, orb(WorkingNow.Thinking(thought, 3)))
        assertEquals(RhoOrbWork.Writing, orb(WorkingNow.Answering(5)))
        assertEquals(RhoOrbWork.Searching, orb(running("read")))
        assertEquals(RhoOrbWork.Tool, orb(running("edit")))
        assertEquals("a question comes before the tool that asks it", RhoOrbWork.Waiting, orb(running("edit"), needsInput = true))
        assertEquals(RhoOrbWork.Done, orb(running("edit"), WorkingActivity.Phase.done, needsInput = true))
        assertEquals(RhoOrbWork.Failed, orb(null, WorkingActivity.Phase.failed))
    }

    @Test
    fun theLineMovesAndSilenceIsSaid() {
        val thinking = WorkingNow.Thinking(thought, 3_100)
        assertEquals("Thinking, 4 min 12 s, 3,100 words", thinking.line(after(252), since = after(250), isChecking = false))
        assertEquals("No word for 30 s. Checking the connection", thinking.line(after(280), since = after(250), isChecking = true))
        assertEquals("only while it really checks", "No word for 31 s", thinking.line(after(281), since = after(250), isChecking = false))
        // A maker that sends no words is not silent.
        assertEquals("Thinking, 1 min 30 s", WorkingNow.Thinking(thought, 0).line(after(90), since = start, isChecking = true))
        assertEquals("Waiting for the model", WorkingNow.Waiting.line(start, since = start, isChecking = false))
        assertEquals("Waiting for the model, 8 s", WorkingNow.Waiting.line(after(8), since = start, isChecking = false))
        // A long command is no silence.
        assertEquals("Running npm test, 2 min 0 s", WorkingNow.Using("Running npm test").line(after(120), since = start, isChecking = true))
        assertEquals("Writing the answer", WorkingNow.Answering(5).line(after(3), since = start, isChecking = false))
    }

    @Test
    fun aLostConnectionIsSaidAtOnce() {
        assertEquals("Connection lost. Trying again", WorkingActivity(isHeld = true, arrival = WorkingArrival(WorkingNow.Waiting, 0.0, sawStart = true)).title)
        assertEquals("Needs your input", WorkingActivity(needsInput = true, arrival = WorkingArrival(WorkingNow.Waiting, 0.0, sawStart = true)).title)
    }

    @Test
    fun theSecondsOutliveScrollingAwayAndNeverStartTooLate() {
        val bridge = SessionScrollEdgeBridge()
        val running = WorkingNow.Using("Running npm test")
        // Already going when the screen opened: nobody here knows since when.
        val first = bridge.arrival(running, 100.0)
        assertEquals("Running npm test", running.line(Instant.ofEpochSecond(160), first.instant, first.sawStart))
        // The same command again is a new step with a new clock.
        assertEquals(150.0, bridge.arrival(running.copy(id = "2"), 150.0).at, 0.0)
        val waiting = bridge.arrival(WorkingNow.Waiting, 200.0)
        assertEquals(waiting, bridge.arrival(WorkingNow.Waiting, 208.0))
        bridge.runEnded()
        assertEquals(270.0, bridge.arrival(WorkingNow.Waiting, 270.0, sawRunStart = true).at, 0.0)
        assertEquals("Waiting for the model, 8 s", WorkingNow.Waiting.line(Instant.ofEpochSecond(208), waiting.instant, waiting.sawStart))
    }
}
