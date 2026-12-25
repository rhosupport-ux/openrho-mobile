package ai.opencode.feature.composer

import ai.opencode.core.strings.localized
import ai.opencode.core.strings.localizedPlural
import ai.opencode.server.model.GuardAnswer
import ai.opencode.server.model.GuardFinding
import ai.opencode.server.model.GuardLevel
import ai.opencode.server.model.GuardPrivate
import ai.opencode.server.model.GuardQuestion
import ai.opencode.server.model.GuardScope
import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.core.ui.SFSymbol
import java.util.Locale

object GuardWords {
    data class Row(val name: String, val text: String, val warns: Boolean = false)

    data class ScopeWords(val title: String, val detail: String? = null)

    fun symbol(kind: String): SFSymbol = when (kind) {
        "delete", "wipe" -> SFSymbol.Trash
        "overwrite", "change" -> SFSymbol.Pencil
        "send", "publish", "connector" -> SFSymbol.ArrowUpRight
        "money", "rules" -> SFSymbol.LockFill
        "secret" -> SFSymbol.Key
        "install" -> SFSymbol.Plus
        "system" -> SFSymbol.Gearshape
        "server" -> SFSymbol.Desktopcomputer
        else -> SFSymbol.Eye
    }

    fun title(agent: String, question: GuardQuestion): String =
        localized(R.string.composer_guard_title, agent, wants(question.first))

    fun privateRead(read: GuardPrivate): String {
        val what = localized(
            when (read.what) {
                "mail" -> R.string.composer_guard_private_mail
                "keys" -> R.string.composer_guard_private_keys
                "server" -> R.string.composer_guard_private_server
                else -> R.string.composer_guard_private_other
            },
        )
        return if (read.model.isEmpty() || read.provider.isEmpty()) {
            localized(R.string.composer_guard_private_unknown, what)
        } else {
            localized(R.string.composer_guard_private, what, read.model, read.provider)
        }
    }

    fun wants(finding: GuardFinding): String {
        val isPath = finding.kind in setOf("delete", "wipe", "overwrite", "change")
        val what = finding.target?.let { if (isPath) lastName(it) else it }.orEmpty()
        val isAdmin = finding.user?.lowercase(Locale.ROOT) in setOf("root", "administrator")
        return when (finding.say) {
            "wipe" -> localized(R.string.composer_guard_wipe, what)
            "delete.folder" -> localized(R.string.composer_guard_delete_folder, what)
            "delete.many" -> localized(R.string.composer_guard_delete_many, what)
            "delete.outside" -> localized(R.string.composer_guard_delete_outside, what)
            "delete.work" -> localized(R.string.composer_guard_delete_work)
            "overwrite" -> localized(R.string.composer_guard_overwrite, what)
            "send.mail" -> localized(R.string.composer_guard_send_mail)
            "send.web" -> localized(R.string.composer_guard_send_web, what)
            "send.github" -> localized(R.string.composer_guard_send_github)
            "send.connector" -> localized(R.string.composer_guard_send_connector)
            "publish.main" -> localized(R.string.composer_guard_publish_main, what)
            "publish.force" -> localized(R.string.composer_guard_publish_force, what)
            "publish.branch" -> localized(R.string.composer_guard_publish_branch, what)
            "publish.package" -> localized(R.string.composer_guard_publish_package)
            "publish.site" -> localized(R.string.composer_guard_publish_site)
            "money" -> localized(R.string.composer_guard_money, what)
            "secret.read" -> localized(R.string.composer_guard_secret_read, what)
            "secret.write" -> localized(R.string.composer_guard_secret_write, what)
            "install.add" -> localized(R.string.composer_guard_install_add, what)
            "install.remove" -> localized(R.string.composer_guard_install_remove, what)
            "install.connector" -> localized(R.string.composer_guard_install_connector, what)
            "system.admin" -> localized(R.string.composer_guard_system_admin)
            "system.startup" -> localized(R.string.composer_guard_system_startup)
            "system.firewall" -> localized(R.string.composer_guard_system_firewall)
            "system.settings" -> localized(R.string.composer_guard_system_settings)
            "rules" -> localized(R.string.composer_guard_rules)
            "server" -> if (isAdmin) {
                localized(R.string.composer_guard_server_admin, what)
            } else {
                localized(R.string.composer_guard_server, what)
            }
            "hidden" -> localized(R.string.composer_guard_hidden)
            "change.file" -> localized(R.string.composer_guard_change_file, what)
            "change.command" -> localized(R.string.composer_guard_change_command)
            "change.tool" -> localized(R.string.composer_guard_change_tool, what)
            "connector.write" -> localized(R.string.composer_guard_connector_write, what)
            "connector.send" -> localized(R.string.composer_guard_connector_send, what)
            "connector.delete" -> localized(R.string.composer_guard_connector_delete, what)
            "connector.unmarked" -> localized(R.string.composer_guard_connector_unmarked, what)
            else -> finding.title
        }
    }

    fun rows(question: GuardQuestion, input: OpenCodeJSONValue?): List<Row> {
        val first = question.first
        return buildList {
            whereItIs(question)?.let { add(Row(localized(R.string.composer_guard_where), it)) }
            if (first.kind == "connector" || first.kind == "money") addAll(letter(input))
            if (first.kind == "connector") first.target?.let { add(Row(localized(R.string.composer_guard_with), it)) }
            if (first.kind == "server") first.user?.let { add(Row(localized(R.string.composer_guard_as), it)) }
            question.findings.drop(1).forEach { add(Row(localized(R.string.composer_guard_also), wants(it))) }
            question.why?.let { add(Row(localized(R.string.composer_guard_why), it)) }
            undo(first)?.let(::add)
        }
    }

    fun allows(question: GuardQuestion, level: GuardLevel): String = question.findings.joinToString(", ") { finding ->
        if (finding.kind != "server") finding.allows
        else localized(
            R.string.composer_guard_allows_server_level,
            finding.allows,
            localized(if (level == GuardLevel.Look) R.string.composer_guard_look_only else R.string.composer_guard_may_change),
        )
    }

    fun scope(scope: GuardScope, question: GuardQuestion): ScopeWords = when (scope) {
        GuardScope.Chat -> ScopeWords(localized(R.string.composer_guard_scope_chat))
        GuardScope.Folder -> ScopeWords(localized(R.string.composer_guard_scope_folder), lastName(question.folder))
        GuardScope.Server -> ScopeWords(localized(R.string.composer_guard_scope_server), question.server?.target)
        GuardScope.Connector -> ScopeWords(localized(R.string.composer_guard_scope_connector), question.first.target)
        GuardScope.Everywhere -> ScopeWords(localized(R.string.composer_guard_scope_everywhere))
    }

    fun levelText(level: GuardLevel, agent: String, question: GuardQuestion): String = when {
        level == GuardLevel.Look && question.askedLevel == GuardLevel.Change ->
            localized(R.string.composer_guard_level_look_stopped, agent)
        level == GuardLevel.Look -> localized(R.string.composer_guard_level_look)
        question.server?.live == true -> localized(R.string.composer_guard_level_live)
        else -> localized(R.string.composer_guard_level_change)
    }

    fun lastName(target: String): String = target.split('/', '\\').filter(String::isNotEmpty).lastOrNull() ?: target

    private fun whereItIs(question: GuardQuestion): String? {
        val first = question.first
        if (first.kind == "publish" && first.say != "publish.package") {
            return localized(R.string.composer_guard_publish_where, lastName(question.folder))
        }
        val target = first.target ?: return null
        if (first.kind !in setOf("delete", "wipe", "overwrite")) return null
        val place = localized(R.string.composer_guard_computer_place, place(target, question.folder))
        val count = first.count?.takeIf { it.isFinite() && it >= Int.MIN_VALUE.toDouble() && it <= Int.MAX_VALUE.toDouble() }?.toInt()
            ?: return place
        return localizedPlural(R.plurals.composer_guard_files, count, place, count)
    }

    private fun place(target: String, folder: String): String {
        val root = folder.trimEnd('/', '\\')
        if (target == root) return lastName(root)
        if (!target.startsWith(root)) return target
        val rest = target.drop(root.length)
        return if (rest.firstOrNull() == '/' || rest.firstOrNull() == '\\') lastName(root) + rest else target
    }

    private fun undo(finding: GuardFinding): Row? {
        if (finding.undo != "yes" && finding.undo != "no") return null
        if (finding.say == "publish.main") return Row(localized(R.string.composer_guard_undo), localized(R.string.composer_guard_undo_publish))
        if (finding.kind == "server") return null
        if (finding.undo == "yes") return Row(localized(R.string.composer_guard_undo), localized(R.string.composer_guard_undo_yes))
        val text = when {
            finding.kind == "delete" || finding.kind == "wipe" -> localized(R.string.composer_guard_undo_delete)
            finding.kind == "send" || finding.say == "connector.send" -> localized(R.string.composer_guard_undo_sent)
            else -> localized(R.string.composer_guard_undo_no)
        }
        return Row(localized(R.string.composer_guard_undo), text, warns = true)
    }

    private fun letter(input: OpenCodeJSONValue?): List<Row> {
        val fields = input?.obj?.entries?.associate { it.key.lowercase(Locale.ROOT) to it.value } ?: return emptyList()
        val names = listOf(
            localized(R.string.composer_guard_to) to listOf("to", "recipient", "recipients", "email", "channel"),
            localized(R.string.composer_guard_about) to listOf("subject", "title"),
            localized(R.string.composer_guard_says) to listOf("body", "message", "text", "content"),
        )
        return names.mapNotNull { (row, keys) ->
            keys.firstNotNullOfOrNull { key -> fields[key]?.let(::words) }?.let { Row(row, it) }
        }
    }

    private fun words(value: OpenCodeJSONValue): String? {
        val text = when (value) {
            is OpenCodeJSONValue.Array -> value.values.mapNotNull { it.string }.joinToString(", ")
            else -> value.string
        }
        return text?.takeIf(String::isNotEmpty)
    }
}

data class GuardPick(
    val isChoosingAlways: Boolean = false,
    val scope: GuardScope? = null,
    val level: GuardLevel? = null,
) {
    fun level(question: GuardQuestion): GuardLevel = level ?: question.askedLevel

    fun scopes(question: GuardQuestion): List<GuardScope> = question.scopes(level(question))

    fun scope(question: GuardQuestion): GuardScope? {
        val offered = scopes(question)
        return scope?.takeIf(offered::contains) ?: offered.firstOrNull()
    }

    fun answer(scope: GuardScope?, question: GuardQuestion): GuardAnswer =
        GuardAnswer(scope = scope, level = if (question.server == null) null else level(question))
}
