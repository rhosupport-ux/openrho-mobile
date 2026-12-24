package ai.opencode.feature.session

import ai.opencode.core.motion.Motion
import ai.opencode.core.motion.PageTransitions
import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.store.PresentationAction
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeContentUnavailable
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeIconButton
import ai.opencode.core.ui.OpenCodeIconButtonStyle
import ai.opencode.core.ui.OpenCodeSearchField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.OpenCodeTopBar
import ai.opencode.core.ui.OpenCodeTopBarBackButton
import ai.opencode.core.ui.SFSymbol
import ai.opencode.server.model.AgentFileReference
import androidx.activity.BackEventCompat
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionFeature.State
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import ai.opencode.core.R as CoreR

/**
 * The session's own folder as a full page (iOS: a sheet): folders and files, a search by name, and
 * the file viewer. Read only. Back leaves a folder, and closes the page at the session's folder.
 */
@Composable
internal fun FilesPage(
    store: StoreOf<State, Action>,
    modifier: Modifier = Modifier,
    onOpenFile: (AgentFileReference) -> Unit,
) {
    val page by store.observe { it.filesPage }
    val isOpen = page != null
    val lastState = remember { mutableStateOf<FilesPageFeature.State?>(null) }
    SideEffect { if (page != null) lastState.value = page }
    val shown = page ?: lastState.value
    val reducedMotion = rememberReduceMotion()
    val host = LocalSessionComposerHost.current
    LaunchedEffect(isOpen) { if (isOpen) host?.dismissComposerKeyboard() }
    val backProgress = remember { Animatable(0f) }
    var backEdge by remember { mutableIntStateOf(BackEventCompat.EDGE_LEFT) }
    val scope = rememberCoroutineScope()
    val send: (FilesPageFeature.Action) -> Unit = { action ->
        store.send(Action.FilesPage(PresentationAction.Presented(action)))
    }
    LaunchedEffect(isOpen) { if (isOpen) send(FilesPageFeature.Action.Task) }
    LaunchedEffect(isOpen) { if (isOpen) backProgress.snapTo(0f) }
    PredictiveBackHandler(enabled = isOpen) { events ->
        // Only leaving the page shrinks it; a folder goes back in place.
        val leaves = store.state.filesPage?.routes?.isEmpty() != false
        try {
            events.collect { event ->
                backEdge = event.swipeEdge
                if (leaves) backProgress.snapTo(event.progress)
            }
            send(FilesPageFeature.Action.BackTapped)
        } catch (cancel: CancellationException) {
            scope.launch { backProgress.animateTo(0f) }
            throw cancel
        }
    }
    val density = LocalDensity.current
    val slidePx = with(density) { PageTransitions.SlideDistance.roundToPx() }
    val leanPx = with(density) { PageTransitions.BackPreviewShift.toPx() }
    val cornerPx = with(density) { PageTransitions.BackPreviewCorner.toPx() }
    val sign = if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1 else 1
    val slide = tween<androidx.compose.ui.unit.IntOffset>(Motion.millis(PageTransitions.DURATION_SECONDS), easing = FastOutSlowInEasing)
    val reducedFade = tween<Float>(Motion.millis(PageTransitions.REDUCED_FADE_SECONDS))
    AnimatedVisibility(
        visible = isOpen,
        modifier = modifier,
        enter = if (reducedMotion) {
            fadeIn(reducedFade)
        } else {
            slideInHorizontally(slide) { slidePx * sign } + fadeIn(
                tween(
                    Motion.millis(PageTransitions.DURATION_SECONDS - PageTransitions.FADE_OUT_SECONDS),
                    delayMillis = Motion.millis(PageTransitions.FADE_OUT_SECONDS),
                    easing = LinearOutSlowInEasing,
                ),
            )
        },
        exit = if (reducedMotion) {
            fadeOut(reducedFade)
        } else {
            slideOutHorizontally(slide) { slidePx * sign } + fadeOut(tween(Motion.millis(PageTransitions.FADE_OUT_SECONDS), easing = FastOutLinearInEasing))
        },
    ) {
        shown?.let { state ->
            val paneLabel = stringResource(R.string.session_files_title)
            Box(
                Modifier
                    .fillMaxSize()
                    .background(OpenCodeTheme.colors.canvas)
                    // Touches stop here rather than reaching the transcript underneath.
                    .pointerInput(Unit) { awaitEachGesture { awaitFirstDown(requireUnconsumed = false) } }
                    .semantics { paneTitle = paneLabel }
                    .graphicsLayer {
                        val progress = backProgress.value
                        if (reducedMotion || progress <= 0f) return@graphicsLayer
                        val scale = 1f - (1f - PageTransitions.BACK_PREVIEW_SCALE) * progress
                        scaleX = scale
                        scaleY = scale
                        translationX = leanPx * progress * if (backEdge == BackEventCompat.EDGE_LEFT) 1f else -1f
                        shape = RoundedCornerShape(cornerPx * progress)
                        clip = true
                    }
                    .testTag("session-files"),
            ) {
                FilesPageContent(state, send, onOpenFile)
            }
        }
    }
}

@Composable
private fun FilesPageContent(
    state: FilesPageFeature.State,
    onAction: (FilesPageFeature.Action) -> Unit,
    onOpenFile: (AgentFileReference) -> Unit,
) {
    AnimatedContent(
        targetState = state.path,
        transitionSpec = {
            val forward = targetState.length >= initialState.length
            (slideInHorizontally { if (forward) it else -it / 3 } + fadeIn()) togetherWith
                (slideOutHorizontally { if (forward) -it / 3 else it } + fadeOut())
        },
        contentKey = { it },
        label = "sessionFilesFolder",
    ) { path ->
        FilesPageFolder(state, path, onAction, onOpenFile)
    }
}

@Composable
private fun FilesPageFolder(
    state: FilesPageFeature.State,
    path: String,
    onAction: (FilesPageFeature.Action) -> Unit,
    onOpenFile: (AgentFileReference) -> Unit,
) {
    val isRoot = path == state.root
    val rows = state.rows(path)
    Column(Modifier.fillMaxSize()) {
        OpenCodeTopBar(
            title = { Text(FilesPageFeature.name(path), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.semantics { heading() }) },
            navigation = { OpenCodeTopBarBackButton(onClick = { onAction(FilesPageFeature.Action.BackTapped) }) },
            actions = { FilesPageMenu(state, onAction) },
            hairline = false,
        )
        if (isRoot) {
            OpenCodeSearchField(
                value = state.query,
                onValueChange = { onAction(FilesPageFeature.Action.QueryChanged(it)) },
                placeholder = stringResource(R.string.session_files_search),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).testTag("session-files-search"),
            )
        }
        Box(Modifier.fillMaxWidth().weight(1f)) {
            LazyColumn(
                Modifier.fillMaxWidth(),
                contentPadding = WindowInsets.navigationBars.asPaddingValues(),
            ) {
                items(rows, key = { it.kind.name + ":" + it.path }) { row ->
                    FilesRow(
                        row = row,
                        onOpen = {
                            if (row.kind == FilesPageFeature.Row.Kind.Folder) onAction(FilesPageFeature.Action.FolderTapped(row.path))
                            else onOpenFile(AgentFileReference(row.path))
                        },
                        onAddToMessage = { onAction(FilesPageFeature.Action.AddToMessageTapped(row)) },
                    )
                }
            }
            FilesPageStatus(state, path, rows, isRoot, onAction)
        }
    }
}

@Composable
private fun FilesPageMenu(state: FilesPageFeature.State, onAction: (FilesPageFeature.Action) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OpenCodeIconButton(
            SFSymbol.Ellipsis,
            contentDescription = stringResource(R.string.session_files_menu),
            onClick = { open = true },
            modifier = Modifier.testTag("session-files-menu"),
            style = OpenCodeIconButtonStyle.Standard,
        )
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.session_files_show_hidden)) },
                leadingIcon = { OpenCodeIcon(if (state.showsHidden) SFSymbol.Eye else SFSymbol.EyeSlash, contentDescription = null, size = 20.dp) },
                trailingIcon = if (state.showsHidden) {
                    { OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 20.dp) }
                } else {
                    null
                },
                onClick = {
                    open = false
                    onAction(FilesPageFeature.Action.ShowsHiddenChanged(!state.showsHidden))
                },
            )
        }
    }
}

@Composable
private fun FilesPageStatus(
    state: FilesPageFeature.State,
    path: String,
    rows: List<FilesPageFeature.Row>,
    isRoot: Boolean,
    onAction: (FilesPageFeature.Action) -> Unit,
) {
    if (isRoot && state.hasSearchQuery) {
        when (val search = state.search) {
            FilesPageFeature.Search.Idle -> Unit
            is FilesPageFeature.Search.Searching -> if (rows.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            }
            is FilesPageFeature.Search.Failed -> OpenCodeContentUnavailable(
                symbol = SFSymbol.ExclamationmarkTriangle,
                title = stringResource(R.string.session_files_search_failed),
                modifier = Modifier.fillMaxSize(),
                description = search.message,
                action = stringResource(CoreR.string.common_try_again),
                onAction = { onAction(FilesPageFeature.Action.SearchRetryTapped) },
            )
            is FilesPageFeature.Search.Results -> if (rows.isEmpty()) {
                OpenCodeContentUnavailable(
                    symbol = SFSymbol.Magnifyingglass,
                    title = stringResource(R.string.session_files_no_match),
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    } else {
        when (val listing = state.listings[path]) {
            null, FilesPageFeature.Listing.Loading -> if (path in state.slowLoads) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            }
            is FilesPageFeature.Listing.Failed -> OpenCodeContentUnavailable(
                symbol = SFSymbol.ExclamationmarkTriangle,
                title = stringResource(R.string.session_files_open_failed),
                modifier = Modifier.fillMaxSize(),
                description = listing.message,
                action = stringResource(CoreR.string.common_try_again),
                onAction = { onAction(FilesPageFeature.Action.RetryTapped) },
            )
            is FilesPageFeature.Listing.Loaded -> if (rows.isEmpty()) {
                OpenCodeContentUnavailable(
                    symbol = SFSymbol.Folder,
                    title = stringResource(R.string.session_files_empty),
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FilesRow(
    row: FilesPageFeature.Row,
    onOpen: () -> Unit,
    onAddToMessage: () -> Unit,
) {
    var menuOpen by remember { mutableStateOf(false) }
    val isFolder = row.kind == FilesPageFeature.Row.Kind.Folder
    Box {
        Row(
            Modifier
                .fillMaxWidth()
                .combinedClickable(
                    role = Role.Button,
                    onClick = onOpen,
                    onLongClick = if (isFolder) null else ({ menuOpen = true }),
                    onLongClickLabel = if (isFolder) null else stringResource(R.string.session_files_add_to_message),
                )
                .heightIn(min = 48.dp)
                .padding(horizontal = 20.dp, vertical = 10.dp)
                .testTag(if (isFolder) "session-files-folder" else "session-files-file"),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            OpenCodeIcon(
                if (isFolder) "folder" else AgentFileReference(row.path).symbolName,
                contentDescription = null,
                size = 22.dp,
                tint = if (isFolder) OpenCodeTheme.colors.accent else OpenCodeTheme.colors.secondaryText,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    row.name,
                    style = OpenCodeTextStyles.body,
                    color = OpenCodeTheme.colors.text,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis,
                )
                row.folder?.let { folder ->
                    Text(
                        folder,
                        style = OpenCodeTextStyles.footnote,
                        color = OpenCodeTheme.colors.secondaryText,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis,
                    )
                }
            }
            if (isFolder) {
                OpenCodeIcon(SFSymbol.ChevronRight, contentDescription = null, size = 16.dp, tint = OpenCodeTheme.colors.tertiaryText)
            }
        }
        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.session_files_add_to_message)) },
                leadingIcon = { OpenCodeIcon(SFSymbol.TextBubble, contentDescription = null, size = 20.dp) },
                onClick = {
                    menuOpen = false
                    onAddToMessage()
                },
            )
        }
    }
}
