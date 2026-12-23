package de.koeven.couchpotato.ui

import androidx.compose.foundation.focusGroup
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRestorer

/**
 * The fixed areas of a screen and the rules between them – the same on Samsung (focus.js, data-zone):
 *  - the top bar ("bar"): ▼ goes into the screen;
 *  - a zone (side list, titles, settings page): ▲ out of it goes to the active tab of the top bar,
 *    coming back into it returns to the element that was focused there last;
 *  - a locked zone keeps the focus inside (categories while editing them).
 *
 * Screens use [rememberFocusZones], hand [FocusZones.bar] to their TopBar and put
 * [focusZone] on each area instead of wiring single elements to each other.
 */
class FocusZones {
    /** The active tab of the top bar. */
    val bar = FocusRequester()
}

@Composable
fun rememberFocusZones(): FocusZones = remember { FocusZones() }

@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.focusZone(zones: FocusZones?, locked: Boolean = false): Modifier =
    this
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
