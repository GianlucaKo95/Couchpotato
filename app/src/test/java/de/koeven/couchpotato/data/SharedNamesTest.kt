package de.koeven.couchpotato.data

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** The shared name test cases (shared/names/display.tsv, episode.tsv) – iPhone and Samsung run the same file. */
class SharedNamesTest {
    private fun rows(name: String): List<List<String>> {
        // Gradle runs unit tests in the module folder (app/); the repo root is one up
        val file = sequenceOf(File("../shared/names/$name"), File("shared/names/$name")).first { it.exists() }
        return file.readLines().filter { it.isNotEmpty() && !it.startsWith("#") }.map { it.split('\t') }
    }

    @Test fun display() {
        for ((raw, want) in rows("display.tsv")) assertEquals(raw, want, Names.display(raw))
    }

    @Test fun episodes() {
        for ((raw, series, n, want) in rows("episode.tsv")) assertEquals(raw, want, Names.episode(raw, series, n.toInt()))
    }
}
