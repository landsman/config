// detekt rule against case twins: two members of one class, object or enum
// whose names differ only in case or separators, such as `MAILS` and `mails()`.
// Why it exists is in the case-twins rule. Written against detekt 1.23.
// Source: https://github.com/landsman/config/tree/main/shared/.agents/skills/review-case-twins
package lint.casetwins

import io.gitlab.arturbosch.detekt.api.CodeSmell
import io.gitlab.arturbosch.detekt.api.Config
import io.gitlab.arturbosch.detekt.api.Debt
import io.gitlab.arturbosch.detekt.api.Entity
import io.gitlab.arturbosch.detekt.api.Issue
import io.gitlab.arturbosch.detekt.api.Rule
import io.gitlab.arturbosch.detekt.api.RuleSet
import io.gitlab.arturbosch.detekt.api.RuleSetProvider
import io.gitlab.arturbosch.detekt.api.Severity
import org.jetbrains.kotlin.psi.KtClass
import org.jetbrains.kotlin.psi.KtClassOrObject
import org.jetbrains.kotlin.psi.KtConstructor
import org.jetbrains.kotlin.psi.KtEnumEntry
import org.jetbrains.kotlin.psi.KtNamedDeclaration
import org.jetbrains.kotlin.psi.KtObjectDeclaration

class CaseTwins(config: Config) : Rule(config) {
    override val issue = Issue(
        javaClass.simpleName,
        Severity.Maintainability,
        "Members of one scope may not differ only in case or separators.",
        Debt.FIVE_MINS,
    )

    // Per class rather than per body: a data class usually has no `{ }`, and its
    // constructor's `val`s are members all the same.
    override fun visitClassOrObject(owner: KtClassOrObject) {
        super.visitClassOrObject(owner)
        // A companion's members are checked with its class: `const val MAILS` in the
        // companion beside `fun mails()` in the class is a twin to every caller.
        if (owner is KtObjectDeclaration && owner.isCompanion()) {
            return
        }
        val members = members(owner) + owner.companionObjects.flatMap { members(it) }
        for (group in caseTwins(members.mapNotNull { it.name })) {
            for (spelling in group.drop(1)) {
                val twin = members.first { it.name == spelling }
                report(
                    CodeSmell(
                        issue,
                        Entity.from(twin),
                        "`$spelling` differs from `${group.first()}` only in case or separators. " +
                            "Name each for what tells it apart.",
                    ),
                )
            }
        }
    }

    /**
     * The named members of one body, with a primary constructor's `val`s and `var`s.
     * A secondary constructor is named after its class, and a nested class is the
     * companion case, so both are left out; an enum entry stays.
     */
    private fun members(owner: KtClassOrObject): List<KtNamedDeclaration> {
        val constructorProperties = (owner as? KtClass)
            ?.primaryConstructorParameters
            ?.filter { it.hasValOrVar() }
            .orEmpty()
        return constructorProperties + owner.declarations
            .filterIsInstance<KtNamedDeclaration>()
            .filter { it !is KtConstructor<*> }
            .filter { it !is KtClassOrObject || it is KtEnumEntry }
    }
}

/**
 * Groups the names that differ only in case or separators, each group holding
 * its distinct spellings. A name repeated as it is (overloads) is not a twin.
 */
fun caseTwins(names: Iterable<String>): List<List<String>> =
    names
        .groupBy { it.lowercase().replace(notLetterOrDigit, "") }
        .filterKeys { it.isNotEmpty() }
        .values
        .map { it.distinct() }
        .filter { it.size > 1 }

private val notLetterOrDigit = Regex("[^\\p{L}\\p{N}]")

/** Listed in `META-INF/services/io.gitlab.arturbosch.detekt.api.RuleSetProvider`. */
class CaseTwinsRuleSetProvider : RuleSetProvider {
    override val ruleSetId = "case-twins"

    override fun instance(config: Config) = RuleSet(ruleSetId, listOf(CaseTwins(config)))
}
