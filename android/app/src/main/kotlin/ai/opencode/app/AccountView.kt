package ai.opencode.app

import ai.opencode.core.R as CoreR
import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeSheetHandle
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.server.rhobear.RhobearMachine
import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay


/** The first start's sign-in page: the ways in, or why there are none right now. */
@Composable
internal fun StartSignIn(store: StoreOf<AppFeature.State, AppFeature.Action>) {
    val flow by store.observe { it.account }
    LaunchedEffect(Unit) { store.send(AppFeature.Action.Account(AccountAction.OptionsRequested)) }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        when {
            flow.methods == null -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            flow.methods.isNullOrEmpty() -> {
                Text(stringResource(R.string.app_account_unreachable), style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.secondaryText, textAlign = TextAlign.Center)
                TextButton(onClick = { store.send(AppFeature.Action.Account(AccountAction.OptionsRequested)) }) { Text(stringResource(CoreR.string.common_try_again)) }
            }
            else -> SignInOptions(store, flow, showsHint = false)
        }
        flow.notice?.let { Text(it, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText, textAlign = TextAlign.Center) }
        flow.error?.let { Text(it, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.destructive, textAlign = TextAlign.Center) }
    }
}

/** Signed in: the account's computers, looked for again while the page shows. */
@Composable
internal fun StartComputers(store: StoreOf<AppFeature.State, AppFeature.Action>) {
    val machines by store.observe { it.account.machines }
    val error by store.observe { it.account.error }
    LaunchedEffect(Unit) {
        while (true) {
            store.send(AppFeature.Action.Account(AccountAction.MachinesRequested))
            delay(5_000)
        }
    }
    for (machine in machines.orEmpty()) androidx.compose.runtime.key(machine.id) {
        MachineRow(machine) { store.send(AppFeature.Action.Account(AccountAction.MachineTapped(machine))) }
    }
    error?.let { Text(it, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.destructive, textAlign = TextAlign.Center) }
}

/** [YourServersSection] in a sheet over the onboarding. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AccountSheet(store: StoreOf<AppFeature.State, AppFeature.Action>, onDismiss: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        modifier = Modifier.statusBarsPadding(),
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        dragHandle = { OpenCodeSheetHandle() },
        shape = OpenCodeShape.sheetTop,
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp)
                .padding(top = 8.dp, bottom = 24.dp).navigationBarsPadding(),
        ) {
            YourServersSection(store)
        }
    }
}

/**
 * "Your servers" on the Servers screen: signed out, RHOBEAR's sign-in (the providers' official buttons, then an
 * emailed link); signed in, the account's computers, each reached through the relay.
 */
@Composable
internal fun YourServersSection(store: StoreOf<AppFeature.State, AppFeature.Action>) {
    val account by store.observe { it.rhobearAccount.value }
    val flow by store.observe { it.account }
    val signedIn = account != null
    var confirmsDelete by rememberSaveable { mutableStateOf(false) }
    if (signedIn && confirmsDelete) DeleteAccountDialog(
        onDismiss = { confirmsDelete = false },
        onDelete = {
            confirmsDelete = false
            store.send(AppFeature.Action.Account(AccountAction.DeleteConfirmed))
        },
    )
    LaunchedEffect(signedIn) {
        store.send(AppFeature.Action.Account(if (signedIn) AccountAction.MachinesRequested else AccountAction.OptionsRequested))
    }
    // Until the cloud offers a way in, the section isn't there at all.
    if (!signedIn && flow.methods.isNullOrEmpty() && flow.notice == null && flow.error == null) return
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(R.string.app_account_your_servers),
                style = OpenCodeTextStyles.headline,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
            if (signedIn) {
                TextButton(
                    onClick = { store.send(AppFeature.Action.Account(AccountAction.SignOutTapped)) },
                    enabled = !flow.isSigningOut && !flow.isDeleting,
                ) {
                    Text(stringResource(if (flow.isSigningOut) R.string.app_account_signing_out else R.string.app_account_sign_out))
                }
            }
        }
        val current = account
        if (current == null) {
            SignInOptions(store, flow)
        } else {
            current.email?.let {
                Text(
                    stringResource(R.string.app_account_signed_in_as, it),
                    style = OpenCodeTextStyles.footnote,
                    color = OpenCodeTheme.colors.secondaryText,
                )
            }
            val machines = flow.machines
            when {
                machines == null && flow.isLoadingMachines -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                machines.isNullOrEmpty() && flow.error == null -> Text(
                    stringResource(R.string.app_account_no_servers),
                    style = OpenCodeTextStyles.body,
                    color = OpenCodeTheme.colors.secondaryText,
                )
                else -> machines.orEmpty().forEach { machine ->
                    androidx.compose.runtime.key(machine.id) {
                        MachineRow(machine) { store.send(AppFeature.Action.Account(AccountAction.MachineTapped(machine))) }
                    }
                }
            }
        }
        if (signedIn && LaunchFeatures.storePlans) PlanSection(store)
        if (signedIn) {
            TextButton(
                onClick = { confirmsDelete = true },
                enabled = !flow.isDeleting && !flow.isSigningOut,
                colors = ButtonDefaults.textButtonColors(contentColor = OpenCodeTheme.colors.destructive),
            ) {
                Text(stringResource(if (flow.isDeleting) R.string.app_account_deleting else R.string.app_account_delete))
            }
        }
        flow.notice?.let {
            Text(
                it,
                style = OpenCodeTextStyles.footnote,
                color = OpenCodeTheme.colors.secondaryText,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        flow.error?.let {
            Text(
                it,
                style = OpenCodeTextStyles.footnote,
                color = OpenCodeTheme.colors.destructive,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
    }
}

/** What deleting the account does, and the choice to go without a copy of the data, before the button works. */
@Composable
private fun DeleteAccountDialog(onDismiss: () -> Unit, onDelete: () -> Unit) {
    var declinesCopy by rememberSaveable { mutableStateOf(false) }
    OpenCodeAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.app_account_delete_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.app_account_delete_message))
                Text(stringResource(R.string.app_account_delete_details, DELETE_DETAILS))
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .toggleable(value = declinesCopy, role = Role.Checkbox, onValueChange = { declinesCopy = it }),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Checkbox(checked = declinesCopy, onCheckedChange = null)
                    Text(stringResource(R.string.app_account_delete_no_copy))
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = onDelete,
                enabled = declinesCopy,
                colors = ButtonDefaults.textButtonColors(contentColor = OpenCodeTheme.colors.destructive),
            ) { Text(stringResource(R.string.app_account_delete)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(CoreR.string.common_cancel)) } },
    )
}

/** The public page that lists what goes, what stays and how to get a copy first. */
private const val DELETE_DETAILS = "rhobear.ai/delete-account"

@Composable
private fun SignInOptions(store: StoreOf<AppFeature.State, AppFeature.Action>, flow: AccountFlow, showsHint: Boolean = true) {
    fun signIn(method: String, email: String? = null) = store.send(AppFeature.Action.Account(AccountAction.SignInTapped(method, email)))
    if (showsHint) Text(
        stringResource(R.string.app_account_sign_in_hint),
        style = OpenCodeTextStyles.body,
        color = OpenCodeTheme.colors.secondaryText,
    )
    val dark = OpenCodeTheme.colors.isDark
    val enabled = !flow.isWorking
    val offered = flow.methods.orEmpty()
    // The providers' own colours, light and dark (Apple HIG, Google Identity and GitHub logo guidelines), the same
    // as RHOBEAR's web sign-in (rhobear-builds cloud/src/billing/signin-buttons.mjs).
    if ("apple" in offered) ProviderButton(
        title = stringResource(R.string.app_account_sign_in_apple),
        mark = R.drawable.ic_sso_apple,
        tinted = true,
        ground = if (dark) Color.White else Color.Black,
        ink = if (dark) Color.Black else Color.White,
        edge = if (dark) Color.White else Color.Black,
        enabled = enabled,
    ) { signIn("apple") }
    if ("google" in offered) ProviderButton(
        title = stringResource(R.string.app_account_sign_in_google),
        mark = R.drawable.ic_sso_google,
        tinted = false,
        ground = if (dark) Color(0xFF131314) else Color.White,
        ink = if (dark) Color(0xFFE3E3E3) else Color(0xFF1F1F1F),
        edge = if (dark) Color(0xFF8E918F) else Color(0xFF747775),
        enabled = enabled,
    ) { signIn("google") }
    if ("github" in offered) ProviderButton(
        title = stringResource(R.string.app_account_sign_in_github),
        mark = R.drawable.ic_sso_github,
        tinted = true,
        ground = if (dark) Color(0xFFF6F8FA) else Color(0xFF24292F),
        ink = if (dark) Color(0xFF24292F) else Color.White,
        edge = if (dark) Color(0xFFF6F8FA) else Color(0xFF24292F),
        enabled = enabled,
    ) { signIn("github") }

    var email by rememberSaveable { mutableStateOf("") }
    var showsEmail by rememberSaveable { mutableStateOf(false) }
    val sentTo = flow.emailSentTo
    if ("email" !in offered) return
    when {
        sentTo != null -> Text(
            stringResource(R.string.app_account_email_sent, sentTo),
            style = OpenCodeTextStyles.footnote,
            color = OpenCodeTheme.colors.secondaryText,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
        showsEmail -> {
            val valid = email.trim().let { it.length in 3..254 && '@' in it && ' ' !in it }
            OpenCodeTextField(
                value = email,
                onValueChange = { email = it },
                label = stringResource(R.string.app_account_email_label),
                placeholder = "you@example.com",
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, autoCorrectEnabled = false, imeAction = ImeAction.Send),
                keyboardActions = KeyboardActions(onSend = { if (valid && enabled) signIn("email", email.trim()) }),
                modifier = Modifier.fillMaxWidth(),
            )
            TextButton(onClick = { signIn("email", email.trim()) }, enabled = valid && enabled) {
                Text(stringResource(R.string.app_account_email_send))
            }
        }
        else -> TextButton(onClick = { showsEmail = true }, enabled = enabled) {
            Text(stringResource(R.string.app_account_email_instead))
        }
    }
}

/** One provider's sign-in button: its mark and approved title, a pill like RHOBEAR's web buttons. */
@Composable
private fun ProviderButton(
    title: String,
    @DrawableRes mark: Int,
    tinted: Boolean,
    ground: Color,
    ink: Color,
    edge: Color,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = CircleShape,
        border = BorderStroke(1.dp, edge),
        colors = ButtonDefaults.buttonColors(
            containerColor = ground,
            contentColor = ink,
            disabledContainerColor = ground.copy(alpha = 0.6f),
            disabledContentColor = ink.copy(alpha = 0.6f),
        ),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp),
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
    ) {
        // Google's G keeps its four colours; Apple's and GitHub's marks take the button's ink.
        if (tinted) Icon(painterResource(mark), contentDescription = null, modifier = Modifier.size(20.dp))
        else Image(painterResource(mark), contentDescription = null, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(12.dp))
        Text(title, style = OpenCodeTextStyles.callout.copy(fontWeight = FontWeight.Medium))
    }
}

@Composable
private fun MachineRow(machine: RhobearMachine, onClick: () -> Unit) {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        contentColor = OpenCodeTheme.colors.text,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.clickable(onClick = onClick).heightIn(min = 72.dp).padding(horizontal = 16.dp, vertical = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            OpenCodeIcon(
                if (machine.os == "windows" || machine.os == "linux" || machine.os == "darwin") SFSymbol.Desktopcomputer else SFSymbol.ServerRack,
                contentDescription = null,
                tint = OpenCodeTheme.colors.secondaryText,
                size = 20.dp,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(machine.name, style = OpenCodeTextStyles.headline, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    stringResource(if (machine.online) R.string.app_account_server_online else R.string.app_account_server_offline),
                    style = OpenCodeTextStyles.footnote,
                    color = OpenCodeTheme.colors.secondaryText,
                )
            }
        }
    }
}
