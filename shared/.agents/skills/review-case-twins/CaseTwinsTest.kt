package lint.casetwins

import kotlin.test.Test
import kotlin.test.assertEquals

class CaseTwinsTest {
    @Test
    fun `names that differ only in case or separators are twins`() {
        assertEquals(
            listOf(listOf("MAILS", "mails"), listOf("MAILS_BOOKED", "mailsBooked")),
            caseTwins(listOf("MAILS", "mails", "MAILS_BOOKED", "mailsBooked", "title", "title")),
        )
    }
}
