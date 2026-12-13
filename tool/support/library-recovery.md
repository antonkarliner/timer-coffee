# Missing recipes, bags or brew history after an update

Start a case by asking Codex to **triage a missing library using this runbook**, then paste the correspondence in the private support thread. The first output is a draft reply and a read-only diagnosis. The operator decides whether to send a message or approve a separate recovery operation. Keep customer addresses, screenshots, references and query results in the private case.

## Intake

Record the platform, version and build, sign-in state when the loss was noticed, email shown in **Settings → Account**, reply address, and whether the affected phone is still available. Ask only for what is missing. Get one missing recipe or bag name, its approximate date, and one older example that still opens. For consumption stats, ask for the approximate date of a missing brew. Record whether a recipe was created or imported and which entry point fails if this is relevant.

Acknowledge a customer's observation that they were signed in. Ask them to keep the app installed, keep the current session and leave local data in place while investigating. Never ask for login codes or passwords. Keep unrelated product suggestions in a separate note.

French intake wording when the customer already confirmed sign-in:

> Merci de m’avoir précisé que vous étiez connectée. Pourriez-vous me donner le nom d’un café ou d’une recette qui manque, la date approximative de son ajout et, si possible, le nom d’un café plus ancien qui apparaît encore ? Pourriez-vous aussi me confirmer l’adresse affichée dans Paramètres → Compte et la version indiquée en bas de l’écran À propos ? En attendant, gardez l’application installée et restez connectée pour préserver les données sur votre téléphone.

## Read-only cloud comparison

Put only the addresses the customer supplied and the examples they named in a private JSON file outside the checkout. Either address can be omitted. An empty examples list gives an inventory before the customer replies.

```json
{
  "addresses": {"app": "app-account@example.com", "reply": "contact@example.com"},
  "examples": [
    {"status": "missing", "name": "Example private recipe"},
    {"status": "working", "name": "Example older bag"}
  ]
}
```

From the app repo, render the query with:

```sh
python3 tool/support/library_recovery_triage.py < /path/to/private-case.json
```

Run the resulting SELECT with the read-only Supabase connector for the Timer.Coffee project. Treat the generated SQL as case data. Its encoded input is reversible. The helper needs no credentials. It looks up exact primary emails, counts active owned recipes, bags and brews per distinct UID, and reports exact case-insensitive name matches, including soft-deleted rows. Imported recipes with a different saved title may need a follow-up scoped to the candidate UID. A null UID warrants checking the Account screen spelling and any linked provider through authorized support tools. A relay address can represent a valid account.

## Choose the next step from the evidence

| Finding | Support action |
| --- | --- |
| Both addresses resolve to the same UID | Compare named records, deletion flags and brew dates. Check whether the same recipe opens from the library and from Recent Recipes. For stats, compare brew UUIDs in the reported period and check any active date filter. |
| The addresses resolve to different UIDs and the missing examples belong to one | Confirm which library the customer wants to use. A different email alone does not establish who controls either account. Verify control before disclosing another library’s contents or proposing a copy. |
| A matching cloud row is soft-deleted | Preserve its ID, deletion timestamp and relevant revision. Investigate the deletion before proposing restoration. |
| Cloud history ends early, or neither account contains the examples | Record the gap and the last known working example. A brew’s creation date does not establish the last successful sync. Preserve the original installation and investigate local partitions or the legacy store through a customer-approved diagnostic. |
| Records are present in the selected cloud account but absent on the phone | Test the exact app version, platform, account selection and entry point. Reproduce with synthetic data on a separate device before prescribing account changes. |

## Verified copy when the customer chooses one

1. Confirm source and destination UIDs, the preferred sign-in, and scope in the private ticket. “Keep everything” includes recipes and steps, favorites and preferences, bags and remaining weights, brew history and its recipe/bag references. Inventory other supported data before promising a complete copy.
2. Verify control of both accounts. One option is to send a fresh support-only reference to each **registered** address and have the customer return both in the case thread. If relay delivery fails, ask the customer to place a fresh reference in the profile they already have open and verify it on that exact UID. Use a separate verified challenge for the destination. Explain the temporary profile change and how to restore it. Bind each challenge to its case, UID and purpose, set an expiry, and mark it used. A screenshot, display name or sender address alone is insufficient.
3. Prepare a dry run by stable IDs. List additions, duplicates, recipe/bag references that need mapping, deletions and conflicting fields. Use the latest value only where revision or timestamp semantics establish an order for that field. A bag version from an unrelated copy or a recipe’s last-used date cannot date every field. Preserve unresolved values and ask which should win.
4. Present the dry run and obtain operator approval for the exact copy. Preserve the source, take a scoped recovery snapshot and apply a reviewed, transactional or retry-safe operation. Confirm a repeated dry run proposes zero additional changes. Keep account deletion, identity linking and email changes as separate decisions.
5. Compare before/after counts, stable IDs and references. Verify representative private recipes open, a known bag has the expected grams and one named brew appears once under the chosen account. Only then draft switching instructions for the verified destination. Ask the customer to confirm the examples on their phone and record the outcome.

## Case summary

Return a short internal note with **observed facts**, **open questions**, **recommended action** and **customer reply in their language**. Record verification status and approval separately. Share example matches with the customer only for accounts they have verified. For recurring reports, group anonymized cases by platform, build and symptom, including cases where the customer was already signed in.
