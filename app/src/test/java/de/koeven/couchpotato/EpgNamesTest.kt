package de.koeven.couchpotato

import de.koeven.couchpotato.data.EpgStore
import org.junit.Assert.assertEquals
import org.junit.Test

/** AP-2.1 – provider channel names and guide ids meet on the same cleaned key. */
class EpgNamesTest {
    @Test fun providerAndGuideMeet() {
        assertEquals("zdf", EpgStore.clean("DE: ZDF HD"))
        assertEquals("zdf", EpgStore.clean("ZDF.de"))
        assertEquals("zdf", EpgStore.clean("|DE| ZDF ᴴᴰ"))
        assertEquals("daserste", EpgStore.clean("DE - Das Erste FHD"))
        assertEquals("daserste", EpgStore.clean("DasErste.de"))
        assertEquals("prosieben", EpgStore.clean("[DE] ProSieben (1080p)"))
        assertEquals("skycinemaaction", EpgStore.clean("Sky Cinema Action HD"))
        assertEquals("kika", EpgStore.clean("KiKA"))
    }
}
