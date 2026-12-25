package ai.opencode.feature.terminals

import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.terminals.Terminal
import ai.opencode.server.terminals.TerminalSize
import ai.opencode.terminal.GivenKey
import java.io.File
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class OwnMachineTests {
    @get:Rule val folder = TemporaryFolder()

    @Test fun anAddressIsReadHoweverItIsWritten() {
        fun read(address: String, user: String = "me") = OwnMachine.of("", address, user)?.let { "${it.user} ${it.host} ${it.port}" }
        assertEquals("me shop.example 22", read("shop.example"))
        assertEquals("me 192.168.1.20 2222", read(" 192.168.1.20:2222 "))
        assertEquals("root shop 22", read("root@shop", user = ""))
        assertEquals("root shop 2200", read("ssh://root@shop:2200"))
        assertEquals("me fd7a::1 22", read("fd7a::1"))
        assertEquals("me fd7a::1 2222", read("[fd7a::1]:2222"))
        for (wrong in listOf("", "two words", "shop:0", "shop:70000", "shop:port", "-oProxyCommand=x", "http://shop", "shop/path")) assertNull(wrong, read(wrong))
        assertNull("nobody to sign in", read("shop", user = ""))
        assertNull("no option for ssh", read("shop", user = "-l"))
    }

    @Test fun aMachineStandsAsAComputerOfItsOwn() {
        val machine = OwnMachine.of("Shop", "fd7a::1", "me")!!
        assertTrue(machine.server.isOwnMachine)
        assertEquals("Shop", machine.server.displayName)
        assertEquals("the trusted fingerprint doesn't make it another one", machine.id, machine.copy(trusted = "SHA256:x").id)
    }

    @Test fun aListIsReadWithOddNamesAndEmptyScreens() {
        val said = "ready\n\u001e@0\t0\tbash\t0\tbash\t/home/me\t0\t1000\t0\n\u001e@7\tmy work\ta:b.c\t2\tnode\t/srv\t1\t990\t0\nhello\n\nwörld 你好\n" +
            "\u001e@7\tother\ta:b.c\t0\tnode\t/srv\t1\t990\t0\n\u001d1002\n"
        val list = listing(said)
        assertEquals(listOf("tmux:0:@0", "tmux:my work:@7"), list.terminals.map { it.key })
        assertEquals(listOf(Terminal.State.Working, Terminal.State.NeedsYou), list.terminals.map { it.state })
        assertEquals(listOf("hello", "", "wörld 你好"), list.terminals.last().lines.dropLastWhile { it.isBlank() })
        assertEquals("missing", listing("missing\n").tmux)
        assertThrows(OpenCodeClientError::class.java) { listing("This account is currently not available.\n") }
        assertNull(opened("missing\n"))
    }

    @Test fun aWindowIsNamedByNumberOnly() {
        assertThrows(IllegalArgumentException::class.java) { SshScripts.attach("@1'; rm x; '", "v", TerminalSize(80, 24)) }
    }

    /** Keys as `ssh-keygen` writes them, made for this test alone. */
    @Test fun aKeyThePersonHasIsReadOrRefusedWithTheReason() {
        assumeTrue(File("/usr/bin/ssh-keygen").canExecute())
        fun made(vararg options: String, passphrase: String = ""): File = File(folder.newFolder(), "key").also { file ->
            val done = ProcessBuilder("/usr/bin/ssh-keygen", "-q", *options, "-N", passphrase, "-C", "test", "-f", file.path).redirectErrorStream(true).start()
            assertTrue(done.waitFor(30, TimeUnit.SECONDS))
            assertEquals(done.inputStream.bufferedReader().readText(), 0, done.exitValue())
        }
        fun read(text: String) = GivenKey.read(text, onRefused = { it.name }) { it.line("test") }
        val kinds = listOf(
            arrayOf("-t", "ed25519"), arrayOf("-t", "ecdsa", "-b", "256"), arrayOf("-t", "ecdsa", "-b", "384"),
            arrayOf("-t", "rsa", "-b", "2048"), arrayOf("-t", "rsa", "-b", "2048", "-m", "PEM"),
        )
        for (kind in kinds) {
            val key = made(*kind)
            assertEquals(kind.joinToString(" "), File("${key.path}.pub").readText().trim(), read("\n" + key.readText().trim()))
        }
        assertEquals("HasPassphrase", read(made("-t", "ed25519", passphrase = "secret").readText()))
        assertEquals("Unreadable", read(""))
        assertEquals("Unreadable", read(File("${made("-t", "ed25519").path}.pub").readText()))
        val key = made("-t", "ed25519").readText()
        assertEquals("Unreadable", read(key.lines().filterIndexed { line, _ -> line != 2 }.joinToString("\n")))
        assertEquals("no log can hold it", "MachineAdded(machine=${machine()}, key=BroughtKey)", TerminalsFeature.Action.MachineAdded(machine(), BroughtKey(key)).toString())
    }

    private fun machine() = OwnMachine.of("", "shop", "me")!!

    /** The scripts themselves, against the tmux of the machine the tests run on, on a socket of their own. */
    @Test fun aViewShowsOneWindowAndLeavesNothingBehind() {
        assumeTrue(File("/usr/bin/tmux").canExecute())
        val made = opened(sh(SshScripts.newWindow))!!
        assertEquals(listOf(made.key), listing(sh(SshScripts.list)).terminals.map { it.key })
        val window = made.key.substringAfterLast(':')
        // Without a terminal of its own the attach itself fails, after the view was made.
        sh(SshScripts.attach(window, "abc-def", TerminalSize(60, 20)))
        assertTrue("a view is no terminal of the person's", listing(sh(SshScripts.list)).terminals.all { it.key == made.key })
        assertEquals(SshScripts.GONE, run(SshScripts.attach("@99", "abc", TerminalSize(60, 20))).first)
        assertFalse(sh("tmux list-sessions").contains("openrho-view-abc:"))
    }

    @After fun end() {
        if (File("/usr/bin/tmux").canExecute()) run("tmux kill-server")
    }

    private fun sh(script: String) = run(script).second

    private fun run(script: String): Pair<Int, String> {
        val process = ProcessBuilder("/bin/sh", "-c", SshScripts.command(script)).redirectErrorStream(false).apply {
            environment().remove("TMUX")
            environment()["TMUX_TMPDIR"] = folder.root.path
            environment()["TERM"] = "xterm-256color"
        }.start()
        process.outputStream.close()
        val said = process.inputStream.readBytes().decodeToString()
        assertTrue(process.waitFor(20, TimeUnit.SECONDS))
        return process.exitValue() to said
    }
}
