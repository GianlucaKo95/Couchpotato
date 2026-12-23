// GENERATED from shared/design/tokens.json by shared/generate.mjs – do not edit by hand.
package de.koeven.couchpotato.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object DesignColors {
    val background = Color(0xFF111517)   // the room: graphite with a breath of petrol
    val panel = Color(0xFF181E21)   // menus, dialogs, player panels
    val surface = Color(0xFF1B2124)   // raised: rows, controls
    val tile = Color(0x14FFFFFF)   // translucent tile background
    val hairline = Color(0x1AFFFFFF)   // borders
    val accent = Color(0xFFE8B86D)   // Couchpotato gold – focus, progress, the current selection, nothing else
    val onAccent = Color(0xFF1B1408)
    val text = Color(0xFFF2F0EC)
    val textSecondary = Color(0xFFC9CDCE)
    val textMuted = Color(0xFF9AA3A6)
    val live = Color(0xFFE5484D)   // the live dot
    val error = Color(0xFFF0A49A)
    val glow = Color(0x47165A61)   // the petrol hint top right of the background
}

object DesignTv {
    val screenPadding = 48.dp
    val cardRadius = 12.dp
    val controlRadius = 8.dp
    val focusRing = 3.dp
    val focusRingGold = 4.dp
    const val focusScale = 1.06f
    const val focusScaleGrid = 1.16f
    const val gridColumnsPoster = 4
    const val gridColumnsLive = 3
    val gridGap = 24.dp
    val textMin = 12.sp
    val textSmall = 14.sp
    val textBody = 16.sp
    val textTitle = 22.sp
    val textHeadline = 28.sp
}
