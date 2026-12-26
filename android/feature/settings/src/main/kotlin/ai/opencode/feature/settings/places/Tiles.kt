package ai.opencode.feature.settings.places

import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.StartFeature.Part

/** What a tile of Everything opens. */
sealed interface TileTarget {
    /** One of our tools' pages, with real results. */
    data class Shelf(val page: String) : TileTarget

    /** One card of the catalog. */
    data class Card(val id: String) : TileTarget

    /** A tool that is only described, with the chat that sets it up. */
    data class About(val name: String) : TileTarget

    data object Catalog : TileTarget
    data object Board : TileTarget
    data object You : TileTarget
    data object Code : TileTarget
    data object Terminals : TileTarget
    data object Computers : TileTarget
    data object Settings : TileTarget
}

data class Tile(
    val id: String,
    val part: Part,
    /** A product's own name, the same in every language; [title] for everything else. */
    val name: String = "",
    val title: Int = 0,
    val line: Int,
    val sign: String,
    val target: TileTarget,
)

/** Every tile is something this app or a server of ours really gives. */
val tiles: List<Tile> = listOf(
    Tile("images", Part.Make, title = R.string.settings_places_images, line = R.string.settings_places_images_line, sign = "s-imagine", target = TileTarget.Shelf("imagine")),
    Tile("search", Part.Make, title = R.string.settings_places_search, line = R.string.settings_places_search_line, sign = "s-search", target = TileTarget.Shelf("search")),
    Tile("voice", Part.Make, title = R.string.settings_places_voice, line = R.string.settings_places_voice_line, sign = "s-voice", target = TileTarget.Shelf("voice")),
    Tile("3d", Part.Make, name = "3D", line = R.string.settings_places_3d_line, sign = "s-shaperho", target = TileTarget.Shelf("3d")),
    Tile("sight", Part.Make, title = R.string.settings_places_sight, line = R.string.settings_places_sight_line, sign = "s-vision", target = TileTarget.Shelf("vision")),
    Tile("look", Part.Make, title = R.string.settings_places_look, line = R.string.settings_places_look_line, sign = "p-market", target = TileTarget.Catalog),
    Tile("shaperho", Part.Apps, name = "ShapeRho", line = R.string.settings_places_shaperho_line, sign = "s-shaperho", target = TileTarget.About("ShapeRho")),
    Tile("gorho", Part.Apps, name = "GoRho", line = R.string.settings_places_gorho_line, sign = "s-gorho", target = TileTarget.About("GoRho")),
    Tile("driverho", Part.Apps, name = "DriveRho", line = R.string.settings_places_driverho_line, sign = "s-driverho", target = TileTarget.Card("driverho")),
    Tile("deskrho", Part.Apps, name = "DeskRho", line = R.string.settings_places_deskrho_line, sign = "s-deskrho", target = TileTarget.Card("deskrho")),
    Tile("demorho", Part.Apps, name = "DemoRho", line = R.string.settings_places_demorho_line, sign = "s-demorho", target = TileTarget.About("DemoRho")),
    Tile("reviews", Part.Apps, name = "Reviews", line = R.string.settings_places_reviews_line, sign = "s-reviews", target = TileTarget.Card("reviews")),
    Tile("projects", Part.Yours, title = R.string.settings_places_projects, line = R.string.settings_places_projects_line, sign = "p-folder", target = TileTarget.Code),
    Tile("terminals", Part.Yours, title = R.string.settings_places_terminals, line = R.string.settings_places_terminals_line, sign = "p-running", target = TileTarget.Terminals),
    Tile("servers", Part.Yours, title = R.string.settings_places_computers, line = R.string.settings_places_computers_line, sign = "s-servers", target = TileTarget.Computers),
    Tile("plugins", Part.Yours, title = R.string.settings_places_plugins, line = R.string.settings_places_plugins_line, sign = "p-plug", target = TileTarget.Settings),
    Tile("board", Part.Yours, title = R.string.settings_places_board, line = R.string.settings_places_board_line, sign = "p-design", target = TileTarget.Board),
    Tile("you", Part.Yours, title = R.string.settings_start_tab_you, line = R.string.settings_places_you_line, sign = "p-keys", target = TileTarget.You),
)

/** Up to two tiles held onto, standing in the bar. */
object BarPins {
    const val MOST = 2
    val key = SharedKey.appStorage("bar-pins", emptyList<String>())

    /** Takes [id] out of the bar, or puts it in while there is room. False when the bar is full. */
    fun toggle(id: String): Boolean {
        val pins = shared(key)
        if (id in pins.value) pins.update { it - id }
        else if (pins.value.size >= MOST) return false
        else pins.update { it + id }
        return true
    }
}
