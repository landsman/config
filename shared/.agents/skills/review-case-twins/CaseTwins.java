// ArchUnit condition against case twins: two fields or methods of one class
// whose names differ only in case or separators, such as `MAILS` and `mails()`.
// Why it exists is in the case-twins rule. It reads bytecode, so it checks
// Kotlin classes too. Written against ArchUnit 1.5.
// Source: https://github.com/landsman/config/tree/main/shared/.agents/skills/review-case-twins
package lint.casetwins;

import com.tngtech.archunit.core.domain.JavaClass;
import com.tngtech.archunit.core.domain.JavaMember;
import com.tngtech.archunit.core.domain.JavaModifier;
import com.tngtech.archunit.lang.ArchCondition;
import com.tngtech.archunit.lang.ConditionEvents;
import com.tngtech.archunit.lang.SimpleConditionEvent;
import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;
import java.util.stream.Stream;

public final class CaseTwins {
	/** {@code classes().should(CaseTwins.HAVE_NO_CASE_TWINS)} in an {@code @ArchTest}. */
	public static final ArchCondition<JavaClass> HAVE_NO_CASE_TWINS =
			new ArchCondition<>("have no fields or methods that differ only in case or separators") {
				@Override
				public void check(JavaClass javaClass, ConditionEvents events) {
					// Fields and methods only: a constructor is `<init>`, a twin of a method `init()`.
					// Synthetic members are the compiler's: an enum's `$VALUES` beside `values()`.
					var names = Stream.concat(javaClass.getFields().stream(), javaClass.getMethods().stream())
							.filter(member -> !member.getModifiers().contains(JavaModifier.SYNTHETIC))
							.map(JavaMember::getName)
							.toList();
					for (var group : caseTwins(names)) {
						events.add(SimpleConditionEvent.violated(
								javaClass,
								javaClass.getName() + ": " + String.join(", ", group)
										+ " differ only in case or separators. Name each for what tells it apart."));
					}
				}
			};

	/**
	 * Groups the names that differ only in case or separators, each group holding its
	 * distinct spellings. A name repeated as it is (overloads, a record's field and its
	 * accessor) is not a twin.
	 */
	public static List<List<String>> caseTwins(Collection<String> names) {
		var spellingsByKey = new LinkedHashMap<String, Set<String>>();
		for (var name : names) {
			var key = NOT_LETTER_OR_DIGIT.matcher(name.toLowerCase(Locale.ROOT)).replaceAll("");
			if (!key.isEmpty()) {
				spellingsByKey.computeIfAbsent(key, ignored -> new LinkedHashSet<>()).add(name);
			}
		}
		return spellingsByKey.values().stream()
				.filter(spellings -> spellings.size() > 1)
				.map(spellings -> List.copyOf(spellings))
				.toList();
	}

	private static final Pattern NOT_LETTER_OR_DIGIT = Pattern.compile("[^\\p{L}\\p{N}]");

	private CaseTwins() {}
}
