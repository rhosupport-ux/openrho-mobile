package ai.opencode.feature.settings.keydoor

import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.ui.Celebration
import ai.opencode.feature.settings.HapticsRecorder
import ai.opencode.feature.settings.Locked
import ai.opencode.feature.settings.SettingsTestShared
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.Action
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.Problem
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.State
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.Step
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.keydoor.KeyDoorClient
import ai.opencode.server.keydoor.KeyDoorError
import ai.opencode.server.keydoor.KeyDoorKeys
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test

/** "Let This Phone Add Keys", step by step. What goes over the wire is KeyDoorWireTests' subject. */
class KeyDoorFeatureTests {
    @get:Rule val isolation = TestIsolationRule()

    private val away = OpenCodeServer(url = "https://relay.test/v1/machines/m1/c", username = "", password = "", name = "Studio")
    private val code = "openrho://door?k=${KeyDoorKeys.fresh().publicKey}&s=${KeyDoorKeys.fresh().publicKey}"
    private val keys = KeyDoorKeys.fresh().copy(computers = listOf(KeyDoorKeys.fresh().publicKey))
    private val haptics = HapticsRecorder()
    private val shared = SettingsTestShared()
    private val saved: KeyDoorKeys? get() = shared.get(ServerSharedKeys.keyDoor)

    private fun client(
        scan: suspend () -> KeyDoorKeys = { throw AssertionError("scan") },
        meet: suspend () -> KeyDoorClient.Meeting = { throw AssertionError("meet") },
        arrive: suspend () -> Unit = { throw AssertionError("arrive") },
    ) = KeyDoorClient(meet = { _, _ -> meet() }, scan = { _, _, _ -> scan() }, send = { _, _ -> throw AssertionError("send") }, arrive = { arrive() })

    private fun TestScope.store(client: KeyDoorClient, state: State = State(away)) = TestStore(state, KeyDoorFeature(), this) {
        this[HapticsClient] = haptics.client
        this[SharedStore] = shared.store
        this[KeyDoorClient] = client
    }

    @Test fun aScanSavesTheKeysThenWaitsForTheComputersOwnAnswer() = runTest {
        val savedWhenItArrived = Locked<KeyDoorKeys?>(null)
        val store = store(client(scan = { keys }, arrive = { savedWhenItArrived.set(saved) }))
        store.send(Action.Scanned(code)) { it.copy(step = Step.Connecting(0)) }
        store.receive(Action.Proven(keys)) { it.copy(step = Step.Connecting(1), isIn = true, celebration = Celebration.Big) }
        store.receive(Action.Arrived) { it.copy(step = Step.Connected) }
        store.finish()
        assertEquals("saved before the first sealed request", keys, savedWhenItArrived.value)
    }

    @Test fun aSecondComputerIsASmallerMoment() = runTest {
        shared.set(ServerSharedKeys.keyDoor, keys)
        val both = keys.copy(computers = keys.computers + KeyDoorKeys.fresh().publicKey)
        val store = store(client(scan = { both }, arrive = {}))
        store.send(Action.Scanned(code)) { it.copy(step = Step.Connecting(0)) }
        store.receive(Action.Proven(both)) { it.copy(step = Step.Connecting(1), isIn = true) }
        store.receive(Action.Arrived) { it.copy(step = Step.Connected) }
        store.finish()
        assertEquals(both, saved)
    }

    @Test fun anotherCodeOrAnotherComputerSavesNothing() = runTest {
        val store = store(client(scan = { throw KeyDoorError(KeyDoorError.Reason.NotThatComputer) }))
        store.send(Action.Scanned("https://example.com")) { it.copy(step = Step.Failed(Problem.OtherCode)) }
        store.send(Action.RetryTapped) { it.copy(step = Step.Scan, attempt = 1) }
        store.send(Action.Scanned(code)) { it.copy(step = Step.Connecting(0)) }
        // It ends there: a scan that isn't proven never goes on to the digits.
        store.receive(Action.Refused(Problem.NotThatComputer)) { it.copy(step = Step.Failed(Problem.NotThatComputer)) }
        store.finish()
        assertNull(saved)
    }

    @Test fun anAnswerThatNeverComesIsAskedForAgainWithoutANewScan() = runTest {
        var asked = 0
        val store = store(client(scan = { keys }, arrive = { if (asked++ == 0) throw OpenCodeClientError("offline") }))
        store.send(Action.Scanned(code)) { it.copy(step = Step.Connecting(0)) }
        store.receive(Action.Proven(keys)) { it.copy(step = Step.Connecting(1), isIn = true, celebration = Celebration.Big) }
        store.receive(Action.Refused(Problem.Unreachable)) { it.copy(step = Step.Failed(Problem.Unreachable)) }
        store.send(Action.RetryTapped) { it.copy(step = Step.Connecting(1), attempt = 1) }
        store.receive(Action.Arrived) { it.copy(step = Step.Connected) }
        store.finish()
    }

    @Test fun aComputerThatDoesNotListThePhoneStartsOver() = runTest {
        val store = store(client(scan = { keys }, arrive = { throw KeyDoorError(KeyDoorError.Reason.NotLetIn) }))
        store.send(Action.Scanned(code)) { it.copy(step = Step.Connecting(0)) }
        store.receive(Action.Proven(keys)) { it.copy(step = Step.Connecting(1), isIn = true, celebration = Celebration.Big) }
        store.receive(Action.Refused(Problem.Closed)) { it.copy(step = Step.Failed(Problem.Closed)) }
        store.send(Action.RetryTapped) { it.copy(step = Step.Scan, isIn = false, attempt = 1) }
        store.finish()
    }

    @Test fun withoutACameraTheComputersFourDigitsDecide() = runTest {
        val computer = TestComputer()
        val store = store(client(meet = { computer.meet() }, arrive = {}))
        store.send(Action.NoCameraTapped) { it.copy(step = Step.Meeting) }
        val met = Action.Met(computer.meeting.await())
        store.receive(met) { it.copy(step = Step.Digits(met.meeting.opening, met.meeting.digits)) }
        assertEquals(computer.sixDigits, met.meeting.digits)
        store.send(Action.AnswerTyped("12"))
        store.send(Action.AnswerTyped(computer.wrong)) { it.copy(step = Step.Digits(met.meeting.opening, met.meeting.digits, left = 2)) }
        assertNull("nothing is saved before the right four", saved)
        store.send(Action.AnswerTyped(computer.fourDigits)) { it.copy(step = Step.Connecting(1), isIn = true, celebration = Celebration.Big) }
        store.receive(Action.Arrived) { it.copy(step = Step.Connected) }
        store.finish()
        assertEquals(listOf(computer.key), saved?.computers)
    }

    @Test fun threeWrongTriesEndItAndSaveNothing() = runTest {
        val computer = TestComputer()
        val store = store(client(meet = { computer.meet() }))
        store.send(Action.NoCameraTapped) { it.copy(step = Step.Meeting) }
        val met = Action.Met(computer.meeting.await())
        val digits = Step.Digits(met.meeting.opening, met.meeting.digits)
        store.receive(met) { it.copy(step = digits) }
        store.send(Action.AnswerTyped(computer.wrong)) { it.copy(step = digits.copy(left = 2)) }
        store.send(Action.AnswerTyped(computer.wrong)) { it.copy(step = digits.copy(left = 1)) }
        store.send(Action.AnswerTyped(computer.wrong)) { it.copy(step = Step.Failed(Problem.WrongDigits)) }
        store.send(Action.AnswerTyped(computer.fourDigits))
        store.finish()
        assertNull(saved)
    }

    @Test fun scanInsteadDropsAMeetingThatIsStillOnItsWay() = runTest {
        val store = store(client(meet = { kotlinx.coroutines.awaitCancellation() }))
        store.send(Action.NoCameraTapped) { it.copy(step = Step.Meeting) }
        store.send(Action.ScanInsteadTapped) { it.copy(step = Step.Scan) }
        store.finish()
    }
}
