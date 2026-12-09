package lint.casetwins;

import static org.junit.jupiter.api.Assertions.assertEquals;

import java.util.List;
import org.junit.jupiter.api.Test;

class CaseTwinsTest {
	@Test
	void namesThatDifferOnlyInCaseOrSeparatorsAreTwins() {
		assertEquals(
				List.of(List.of("MAILS", "mails"), List.of("MAILS_BOOKED", "mailsBooked")),
				CaseTwins.caseTwins(List.of("MAILS", "mails", "MAILS_BOOKED", "mailsBooked", "title", "title")));
	}
}
