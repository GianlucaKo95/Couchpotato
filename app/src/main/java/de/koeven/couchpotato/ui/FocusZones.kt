package de.koeven.couchpotato.ui

import androidx.compose.foundation.focusGroup
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer

/**
 * The fixed areas of a screen and the rules between them – the same on Samsung (focus.js, data-zone):
 *  - the top bar ("bar"): ▼ goes into the screen;
 *  - a zone (side list, titles, settings page): ▲ out of it goes to the active tab of the top bar,
 *    coming back into it returns to the element that was focused there last;
 *  - a locked zone keeps the focus inside (categories while editing them);
 *  - in a grid, ◀ from the first column always goes to the side list ([leftToSide]), ▶ at the end
 *    of a row goes on to the next row (TitleGrid).
 *
 * Screens use [rememberFocusZones], hand [FocusZones.bar] to their TopBar and put
 * [focusZone] on each area instead of wiring single elements to each other.
 */
class FocusZones {
    /** The active tab of the top bar. */
    val bar = FocusRequester()
    /** The side list (categories); entering it returns to the category focused there last. */
    val side = FocusRequester()
}

@Composable
fun rememberFocusZones(): FocusZones = remember { FocusZones() }

@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.focusZone(zones: FocusZones?, locked: Boolean = false, requester: FocusRequester? = null): Modifier =
    (if (requester != null) this.focusRequester(requester) else this)
        .focusProperties {
            exit = { direction ->
                when {
                    locked -> FocusRequester.Cancel
                    direction == FocusDirection.Up && zones != null -> zones.bar
                    else -> FocusRequester.Default
                }
            }
        }
        .focusRestorer()
        .focusGroup()

/** First column of a grid: ◀ goes to the side list, never back into the row above. */
fun Modifier.leftToSide(zones: FocusZones?, firstColumn: Boolean): Modifier =
    if (zones == null || !firstColumn) this else this.focusProperties { left = zones.side }
