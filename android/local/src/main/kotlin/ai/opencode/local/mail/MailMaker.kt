package ai.opencode.local.mail

/**
 * Mail companies whose server is filled in (iOS `MailMaker`). Each one was read on its own help page
 * and greeted on 25 December 2026.
 */
data class MailMaker(
    val name: String,
    val host: String,
    /** The company's own page about the password an app gets. */
    val help: String,
    /** False where an app can't get in with any password. */
    val takesPassword: Boolean = true,
    /** False where the usual password goes in, once the company's mail settings allow other programs (Yahoo Japan). */
    val appPassword: Boolean = true,
    private val domains: List<String>,
    /** `yahoo.` stands for yahoo.com, yahoo.de and the others. */
    private val starts: List<String> = emptyList(),
) {
    /** Where the help link goes, in words: shown under the link, so nobody is sent away without knowing where. */
    val helpHost: String get() = java.net.URI(help).host.orEmpty().removePrefix("www.")

    companion object {
        const val PORT = 993
        private val LAND = Regex("[a-z]{2,3}([.][a-z]{2})?")

        val all = listOf(
            MailMaker("Gmail", "imap.gmail.com", "https://support.google.com/accounts/answer/185833", domains = listOf("gmail.com", "googlemail.com")),
            MailMaker("iCloud", "imap.mail.me.com", "https://support.apple.com/en-us/102654", domains = listOf("icloud.com", "me.com", "mac.com")),
            // Yahoo Japan is another company with its own server: it must come before "yahoo." below.
            MailMaker("Yahoo Japan", "imap.mail.yahoo.co.jp", "https://support.yahoo-net.jp/PccMail/s/", appPassword = false, domains = listOf("yahoo.co.jp")),
            MailMaker(
                "Yahoo", "imap.mail.yahoo.com", "https://help.yahoo.com/kb/SLN15241.html",
                domains = listOf("ymail.com", "rocketmail.com"), starts = listOf("yahoo."),
            ),
            MailMaker("Fastmail", "imap.fastmail.com", "https://www.fastmail.com/help/articles/360058752854/", domains = listOf("fastmail.com", "fastmail.fm")),
            MailMaker("Spacemail", "mail.spacemail.com", "https://www.spaceship.com/knowledgebase/", domains = listOf("spacemail.com")),
            MailMaker("Zoho", "imap.zoho.com", "https://www.zoho.com/mail/help/imap-access.html", domains = listOf("zoho.com", "zohomail.com")),
            MailMaker(
                "GMX", "imap.gmx.com", "https://support.gmx.com/security/2fa/application-specific-passwords.html",
                domains = listOf("gmx.com", "gmx.us"),
            ),
            MailMaker(
                "GMX", "imap.gmx.net", "https://support.gmx.com/security/2fa/application-specific-passwords.html",
                domains = listOf("gmx.net", "gmx.de", "gmx.at", "gmx.ch"),
            ),
            // Its server says LOGINDISABLED: only Microsoft's own sign-in gets in.
            MailMaker(
                "Outlook.com", "outlook.office365.com",
                "https://support.microsoft.com/en-us/office/modern-authentication-methods-now-needed-to-continue-syncing-outlook-email-in-non-microsoft-email-apps-c5d65390-9676-4763-b41f-d7986499a90d",
                takesPassword = false, domains = listOf("msn.com"), starts = listOf("outlook.", "hotmail.", "live."),
            ),
        )

        fun of(address: String): MailMaker? {
            val domain = domain(address)
            return all.firstOrNull { maker -> domain in maker.domains || maker.starts.any { domain.startsWith(it) && LAND.matches(domain.removePrefix(it)) } }
        }

        /** For an address at a person's own domain, whose server they typed. */
        fun at(host: String): MailMaker? = all.firstOrNull { it.host == host.trim().lowercase() }

        fun isAddress(text: String): Boolean {
            val at = text.indexOf('@')
            return at > 0 && at == text.lastIndexOf('@') && domain(text).contains('.') && text.none { it.isWhitespace() || it.isISOControl() }
        }

        private fun domain(address: String) = address.substringAfterLast('@', "").trim().lowercase()
    }
}
