package ai.opencode.local

import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.isThisPhone
import ai.opencode.server.model.OpenCodeContextReading
import ai.opencode.server.model.OpenCodeDirectoryListing
import ai.opencode.server.model.OpenCodeModelCatalog
import ai.opencode.server.model.OpenCodePendingRequests
import ai.opencode.server.model.OpenCodeServerCapabilities
import ai.opencode.server.model.OpenCodeSessionFamily
import ai.opencode.server.model.OpenCodeSessionPage
import ai.opencode.server.model.OpenCodeSessionPageRequest
import ai.opencode.server.model.OpenCodeTranscriptPage
import java.util.UUID

/**
 * This client, with the phone answering for [thisPhoneServer] (iOS `OpenCodeClient.answering`). Every other
 * server goes where it went before. What a phone can't do (folders, shells, a computer's connectors)
 * answers "none"; anything left out here ends as an address the network can't reach.
 */
fun OpenCodeClient.answering(phone: LocalServer, models: suspend () -> OpenCodeModelCatalog): OpenCodeClient {
    val computer = this
    suspend fun <T> OpenCodeServer.pick(here: suspend () -> T, there: suspend () -> T): T = if (isThisPhone) here() else there()
    return copy(
        health = { server -> server.pick({ }, { computer.health(server) }) },
        homeSnapshot = { server -> server.pick({ phone.snapshot() }, { computer.homeSnapshot(server) }) },
        activeSessionParents = { server, ids, roots -> server.pick({ emptyMap() }, { computer.activeSessionParents(server, ids, roots) }) },
        homeAttention = { server, roots, directories ->
            server.pick({ phone.openQuestions(roots.map { it.id }).map { it.sessionID }.toSet() }, { computer.homeAttention(server, roots, directories) })
        },
        pushedWork = { server, id -> server.pick({ null }, { computer.pushedWork(server, id) }) },
        searchSessions = { server, query, limit -> server.pick({ phone.sessions(query).take(limit) }, { computer.searchSessions(server, query, limit) }) },
        mentionSessions = { server, query, limit -> server.pick({ phone.sessions(query).take(limit) }, { computer.mentionSessions(server, query, limit) }) },
        sessionPage = { server, request, limit ->
            server.pick(
                { OpenCodeSessionPage(phone.sessions((request as? OpenCodeSessionPageRequest.Search)?.text.orEmpty()), next = null) },
                { computer.sessionPage(server, request, limit) },
            )
        },
        archivedSessions = { server, query, limit ->
            server.pick({ phone.sessions(query, archived = true).take(limit) }, { computer.archivedSessions(server, query, limit) })
        },
        transcript = { server, id, limit -> server.pick({ phone.transcript(id, limit) }, { computer.transcript(server, id, limit) }) },
        historyPage = { server, id, cursor ->
            server.pick({ OpenCodeTranscriptPage(phone.transcript(id, Int.MAX_VALUE), next = null) }, { computer.historyPage(server, id, cursor) })
        },
        message = { server, id, messageID -> server.pick({ phone.message(messageID, id) }, { computer.message(server, id, messageID) }) },
        sendPrompt = { server, id, text, attachments, files, messageID, delivery ->
            server.pick({
                if (attachments.isNotEmpty() || files.isNotEmpty()) throw OpenCodeClientError(localized(R.string.local_text_only, ThisDevice.name))
                phone.send(text, messageID, id)
            }, { computer.sendPrompt(server, id, text, attachments, files, messageID, delivery) })
        },
        sendDeliveredPrompt = { server, id, text, delivery ->
            server.pick({ "msg_${UUID.randomUUID()}".also { phone.send(text, it, id) } }, { computer.sendDeliveredPrompt(server, id, text, delivery) })
        },
        assistantReply = { server, id, messageID -> server.pick({ phone.reply(messageID, id) }, { computer.assistantReply(server, id, messageID) }) },
        runReply = { server, id, messageID -> server.pick({ phone.reply(messageID, id) }, { computer.runReply(server, id, messageID) }) },
        waitForIdle = { server, id -> server.pick({ phone.waitUntilQuiet(id) }, { computer.waitForIdle(server, id) }) },
        isSessionActive = { server, id -> server.pick({ phone.isRunning(id) }, { computer.isSessionActive(server, id) }) },
        interrupt = { server, id -> server.pick({ phone.stop(id) }, { computer.interrupt(server, id) }) },
        takesThinkingAsks = { server -> !server.isThisPhone && computer.takesThinkingAsks(server) },
        offersForYou = { server -> !server.isThisPhone && computer.offersForYou(server) },
        createSession = { server, directory, id -> server.pick({ phone.create(id) }, { computer.createSession(server, directory, id) }) },
        createSessionAsAgent = { server, directory, id, agent ->
            server.pick(
                { phone.create(id) },
                { computer.createSessionAsAgent?.invoke(server, directory, id, agent) ?: computer.createSession(server, directory, id) },
            )
        },
        defaultDirectory = { server -> server.pick({ LocalServer.DIRECTORY }, { computer.defaultDirectory(server) }) },
        chatConnectors = { server, directory, sessionID ->
            server.pick({ throw OpenCodeClient.chatConnectorsUnsupported }, { computer.chatConnectors(server, directory, sessionID) })
        },
        setChatConnector = { server, directory, sessionID, serverName, on ->
            server.pick({ throw OpenCodeClient.chatConnectorsUnsupported }, { computer.setChatConnector(server, directory, sessionID, serverName, on) })
        },
        getSession = { server, id -> server.pick({ phone.session(id) }, { computer.getSession(server, id) }) },
        deleteSession = { server, id -> server.pick({ phone.delete(id) }, { computer.deleteSession(server, id) }) },
        renameSession = { server, id, title -> server.pick({ phone.rename(id, title) }, { computer.renameSession(server, id, title) }) },
        archiveSession = { server, id -> server.pick({ phone.archive(id, true) }, { computer.archiveSession(server, id) }) },
        unarchiveSession = { server, id -> server.pick({ phone.archive(id, false) }, { computer.unarchiveSession(server, id) }) },
        viewSession = { server, id, idle ->
            server.pick({ phone.change(id) { it.copy(viewedMilliseconds = idle) } }, { computer.viewSession(server, id, idle) })
        },
        sessionFamily = { server, root ->
            server.pick(
                { OpenCodeSessionFamily(listOf(phone.session(root.id)), if (phone.isRunning(root.id)) setOf(root.id) else emptySet()) },
                { computer.sessionFamily(server, root) },
            )
        },
        modelCatalog = { server, directory -> server.pick({ models() }, { computer.modelCatalog(server, directory) }) },
        switchModel = { server, id, model -> server.pick({ phone.use(model, id) }, { computer.switchModel(server, id, model) }) },
        familyPendingRequests = { server, ids, directory ->
            server.pick({ OpenCodePendingRequests(phone.openQuestions(ids)) }, { computer.familyPendingRequests(server, ids, directory) })
        },
        replyPermission = { server, id, requestID, reply, message ->
            server.pick({ phone.answer(requestID, reply) }, { computer.replyPermission(server, id, requestID, reply, message) })
        },
        pendingInputs = { server, id -> server.pick({ emptyList() }, { computer.pendingInputs(server, id) }) },
        guardState = { server, id -> server.pick({ null }, { computer.guardState(server, id) }) },
        guardEverywhere = { server -> server.pick({ null }, { computer.guardEverywhere(server) }) },
        guardGrants = { server -> server.pick({ emptyList() }, { computer.guardGrants(server) }) },
        goal = { server, directory, id -> server.pick({ null }, { computer.goal(server, directory, id) }) },
        contextUsage = { server, id -> server.pick({ OpenCodeContextReading.Inconclusive }, { computer.contextUsage(server, id) }) },
        listDirectory = { server, path ->
            server.pick({ OpenCodeDirectoryListing(LocalServer.DIRECTORY, folders = emptyList()) }, { computer.listDirectory(server, path) })
        },
        runningShells = { server, directory -> server.pick({ emptyList() }, { computer.runningShells(server, directory) }) },
        runningJobs = { server, id -> server.pick({ emptyList() }, { computer.runningJobs(server, id) }) },
        serverCapabilities = { server -> server.pick({ OpenCodeServerCapabilities.empty }, { computer.serverCapabilities(server) }) },
        integrations = { server -> server.pick({ emptyList() }, { computer.integrations(server) }) },
        skills = { server, directory -> server.pick({ emptyList() }, { computer.skills(server, directory) }) },
        agents = { server, directory -> server.pick({ emptyList() }, { computer.agents(server, directory) }) },
        primaryAgents = { server, directory -> server.pick({ emptyList() }, { computer.primaryAgents(server, directory) }) },
        commands = { server, directory -> server.pick({ emptyList() }, { computer.commands(server, directory) }) },
        findFiles = { server, directory, query, limit -> server.pick({ emptyList() }, { computer.findFiles(server, directory, query, limit) }) },
        offersPush = { server -> server.pick({ false }, { computer.offersPush(server) }) },
        mutedPushSessions = { server, deviceID -> server.pick({ null }, { computer.mutedPushSessions(server, deviceID) }) },
        events = { server -> if (server.isThisPhone) phone.events() else computer.events(server) },
    )
}
