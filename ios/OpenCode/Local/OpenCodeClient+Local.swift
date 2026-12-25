import Foundation

nonisolated extension OpenCodeClient {
  /// This client, with the phone answering for `OpenCodeServer.thisPhone`. Every other server goes where it went before.
  /// What a phone can't do (folders, shells, a computer's connectors) answers "none" or says so.
  func answering(for phone: LocalServer, models: @escaping @Sendable () async -> OpenCodeModelCatalog) -> Self {
    let computer = self
    var client = self
    client.health = { server throws(OpenCodeClientError) in
      if !server.isThisPhone { try await computer.health(server) }
    }
    client.homeSnapshot = { server throws(OpenCodeClientError) in
      server.isThisPhone ? await phone.snapshot() : try await computer.homeSnapshot(server)
    }
    client.activeSessionParents = { server, sessions, known throws(OpenCodeClientError) in
      server.isThisPhone ? [:] : try await computer.activeSessionParents(server, sessions, known)
    }
    client.homeAttention = { server, roots, directories throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.homeAttention(server, roots, directories) }
      return Set(await phone.openQuestions(in: roots.map(\.id)).map(\.sessionID))
    }
    client.searchSessions = { server, query, limit throws(OpenCodeClientError) in
      server.isThisPhone ? Array(await phone.sessions(matching: query).prefix(limit)) : try await computer.searchSessions(server, query, limit)
    }
    client.mentionSessions = { server, query, limit throws(OpenCodeClientError) in
      server.isThisPhone ? Array(await phone.sessions(matching: query).prefix(limit)) : try await computer.mentionSessions(server, query, limit)
    }
    client.sessionPage = { server, request, limit throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.sessionPage(server, request, limit) }
      return OpenCodeSessionPage(sessions: await phone.sessions(matching: request.phoneQuery), next: nil)
    }
    client.archivedSessionPage = { server, request, limit throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.archivedSessionPage(server, request, limit) }
      return OpenCodeSessionPage(sessions: await phone.sessions(matching: request.phoneQuery, archived: true), next: nil)
    }
    client.transcript = { server, id, limit throws(OpenCodeClientError) in
      server.isThisPhone ? try await phone.transcript(id, limit: limit) : try await computer.transcript(server, id, limit)
    }
    client.beginTranscript = { server, id, limit, includeSession in
      server.isThisPhone ? nil : computer.beginTranscript(server, id, limit, includeSession)
    }
    client.historyPage = { server, id, cursor throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.historyPage(server, id, cursor) }
      return OpenCodeTranscriptPage(items: try await phone.transcript(id, limit: .max), next: nil)
    }
    client.message = { server, id, messageID throws(OpenCodeClientError) in
      server.isThisPhone ? try await phone.message(messageID, in: id) : try await computer.message(server, id, messageID)
    }
    client.sendPrompt = { server, id, text, attachments, files, messageID, delivery throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.sendPrompt(server, id, text, attachments, files, messageID, delivery) }
      guard attachments.isEmpty, files.isEmpty else {
        throw OpenCodeClientError(message: "The model on this iPhone reads text only. Send this to your computer.")
      }
      try await phone.send(text, id: messageID, to: id)
    }
    client.sendDeliveredPrompt = { server, id, text, delivery throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.sendDeliveredPrompt(server, id, text, delivery) }
      let messageID = "msg_" + UUID().uuidString.lowercased()
      try await phone.send(text, id: messageID, to: id)
      return messageID
    }
    client.assistantReply = { server, id, messageID throws(OpenCodeClientError) in
      server.isThisPhone ? try await phone.reply(to: messageID, in: id) : try await computer.assistantReply(server, id, messageID)
    }
    client.runReply = { server, id, messageID throws(OpenCodeClientError) in
      server.isThisPhone ? try await phone.reply(to: messageID, in: id) : try await computer.runReply(server, id, messageID)
    }
    client.isSessionActive = { server, id throws(OpenCodeClientError) in
      server.isThisPhone ? await phone.isRunning(id) : try await computer.isSessionActive(server, id)
    }
    client.interrupt = { server, id throws(OpenCodeClientError) in
      server.isThisPhone ? await phone.stop(id) : try await computer.interrupt(server, id)
    }
    client.createSession = { server, directory, id throws(OpenCodeClientError) in
      server.isThisPhone ? try await phone.create(id) : try await computer.createSession(server, directory, id)
    }
    client.createSessionAsAgent = { server, directory, id, agent throws(OpenCodeClientError) in
      if server.isThisPhone { return try await phone.create(id) }
      if let create = computer.createSessionAsAgent { return try await create(server, directory, id, agent) }
      return try await computer.createSession(server, directory, id)
    }
    client.chatConnectors = { server, directory, sessionID throws(OpenCodeClientError) in
      if server.isThisPhone { throw .chatConnectorsUnsupported }
      return try await computer.chatConnectors(server, directory, sessionID)
    }
    client.setChatConnector = { server, directory, sessionID, serverName, on throws(OpenCodeClientError) in
      if server.isThisPhone { throw .chatConnectorsUnsupported }
      try await computer.setChatConnector(server, directory, sessionID, serverName, on)
    }
    client.getSession = { server, id throws(OpenCodeClientError) in
      server.isThisPhone ? try await phone.session(id) : try await computer.getSession(server, id)
    }
    client.deleteSession = { server, id throws(OpenCodeClientError) in
      if server.isThisPhone { try await phone.delete(id) } else { try await computer.deleteSession(server, id) }
    }
    client.renameSession = { server, id, title throws(OpenCodeClientError) in
      if server.isThisPhone { try await phone.rename(id, to: title) } else { try await computer.renameSession(server, id, title) }
    }
    client.archiveSession = { server, id throws(OpenCodeClientError) in
      if server.isThisPhone { try await phone.archive(id, true) } else { try await computer.archiveSession(server, id) }
    }
    client.unarchiveSession = { server, id throws(OpenCodeClientError) in
      if server.isThisPhone { try await phone.archive(id, false) } else { try await computer.unarchiveSession(server, id) }
    }
    client.viewSession = { server, id, idle throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.viewSession(server, id, idle) }
      try await phone.change(id) { $0.viewedMilliseconds = idle }
    }
    client.sessionFamily = { server, root throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.sessionFamily(server, root) }
      return OpenCodeSessionFamily(sessions: [try await phone.session(root.id)], activeSessionIDs: await phone.isRunning(root.id) ? [root.id] : [])
    }
    client.modelCatalog = { server, directory throws(OpenCodeClientError) in
      server.isThisPhone ? await models() : try await computer.modelCatalog(server, directory)
    }
    client.switchModel = { server, id, model throws(OpenCodeClientError) in
      if server.isThisPhone { try await phone.use(model, in: id) } else { try await computer.switchModel(server, id, model) }
    }
    client.familyPendingRequests = { server, ids, directory throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.familyPendingRequests(server, ids, directory) }
      return OpenCodePendingRequests(permissions: await phone.openQuestions(in: ids))
    }
    client.replyPermission = { server, id, requestID, reply, message throws(OpenCodeClientError) in
      if server.isThisPhone { try await phone.answer(requestID, reply) } else { try await computer.replyPermission(server, id, requestID, reply, message) }
    }
    client.pendingInputs = { server, id throws(OpenCodeClientError) in
      server.isThisPhone ? [] : try await computer.pendingInputs(server, id)
    }
    client.contextUsage = { server, id throws(OpenCodeClientError) in
      server.isThisPhone ? .inconclusive : try await computer.contextUsage(server, id)
    }
    client.defaultDirectory = { server in
      server.isThisPhone ? LocalServer.project.directory : await computer.defaultDirectory(server)
    }
    client.listDirectory = { server, path throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.listDirectory(server, path) }
      return OpenCodeDirectoryListing(directory: LocalServer.project.directory, folders: [])
    }
    client.runningShells = { server, directory throws(OpenCodeClientError) in
      server.isThisPhone ? [] : try await computer.runningShells(server, directory)
    }
    client.runningJobs = { server, id throws(OpenCodeClientError) in
      server.isThisPhone ? [] : try await computer.runningJobs(server, id)
    }
    client.serverCapabilities = { server throws(OpenCodeClientError) in
      guard server.isThisPhone else { return try await computer.serverCapabilities(server) }
      return OpenCodeServerCapabilities(location: nil, mcpServers: [], skills: [], accounts: [])
    }
    client.skills = { server, directory throws(OpenCodeClientError) in server.isThisPhone ? [] : try await computer.skills(server, directory) }
    client.agents = { server, directory throws(OpenCodeClientError) in server.isThisPhone ? [] : try await computer.agents(server, directory) }
    client.primaryAgents = { server, directory throws(OpenCodeClientError) in server.isThisPhone ? [] : try await computer.primaryAgents(server, directory) }
    client.commands = { server, directory throws(OpenCodeClientError) in server.isThisPhone ? [] : try await computer.commands(server, directory) }
    client.findFiles = { server, directory, query, limit throws(OpenCodeClientError) in server.isThisPhone ? [] : try await computer.findFiles(server, directory, query, limit) }
    client.events = { server in server.isThisPhone ? phone.events() : computer.events(server) }
    return client
  }
}

private nonisolated extension OpenCodeSessionPageRequest {
  var phoneQuery: String { if case let .search(query) = self { query } else { "" } }
}
