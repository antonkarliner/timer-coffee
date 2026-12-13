"""Render one read-only Supabase query from a private support case on stdin."""

import base64
import json
import sys


# Only the validated base64 payload is substituted. Customer text never becomes SQL.
QUERY = """
WITH input AS (
  SELECT convert_from(decode('__CASE__', 'base64'), 'UTF8')::jsonb AS data
), addresses AS (
  SELECT key AS source, lower(trim(value)) AS email
  FROM input, LATERAL jsonb_each_text(data->'addresses')
), candidates AS (
  SELECT a.source, u.id
  FROM addresses a
  LEFT JOIN auth.users u ON lower(u.email) = a.email
), owners AS (
  SELECT DISTINCT id FROM candidates WHERE id IS NOT NULL
), examples AS (
  SELECT item->>'status' AS status, item->>'name' AS name
  FROM input, LATERAL jsonb_array_elements(data->'examples') AS item
), inventory AS (
  SELECT o.id,
    (SELECT count(*) FROM public.user_recipes r
     WHERE r.vendor_id = 'usr-' || o.id::text AND r.is_deleted IS NOT TRUE) AS recipes,
    (SELECT count(*) FROM public.user_coffee_beans b
     WHERE b.user_id = o.id AND b.is_deleted IS NOT TRUE) AS bags,
    (SELECT count(*) FROM public.user_stats s
     WHERE s.user_id = o.id AND s.is_deleted IS NOT TRUE) AS brews,
    (SELECT max(s.created_at) FROM public.user_stats s
     WHERE s.user_id = o.id AND s.is_deleted IS NOT TRUE) AS latest_recorded_brew
  FROM owners o
), matches AS (
  SELECT e.status, e.name, o.id AS owner_id, 'recipe' AS kind, r.id::text AS record_id,
         r.is_deleted, NULL::numeric AS grams
  FROM owners o JOIN public.user_recipes r ON r.vendor_id = 'usr-' || o.id::text
  JOIN examples e ON EXISTS (
    SELECT 1 FROM public.user_recipe_localizations l WHERE l.recipe_id = r.id
    AND lower(trim(l.name)) = lower(trim(e.name)))
  UNION ALL
  SELECT e.status, e.name, o.id, 'bag', b.beans_uuid::text, b.is_deleted, b.package_weight_grams
  FROM owners o JOIN public.user_coffee_beans b ON b.user_id = o.id
  JOIN examples e ON lower(trim(b.name)) = lower(trim(e.name))
)
SELECT (SELECT jsonb_agg(to_jsonb(c) ORDER BY source) FROM candidates c) AS account_lookup,
       (SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY id), '[]') FROM inventory i) AS inventory,
       (SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY name, owner_id, record_id), '[]')
        FROM matches m) AS matching_examples
""".strip()


def render(case):
    if not isinstance(case, dict):
        raise ValueError("Expected a JSON object")
    addresses = case.get("addresses")
    if not isinstance(addresses, dict) or not addresses or not addresses.keys() <= {"app", "reply"}:
        raise ValueError("Supply the known app or reply address under addresses")
    for value in addresses.values():
        if not isinstance(value, str) or value.count("@") != 1 or not all(value.strip().split("@")):
            raise ValueError("Each supplied address must be an email address")
    examples = case.get("examples", [])
    if not isinstance(examples, list):
        raise ValueError("examples must be a list")
    for item in examples:
        if (not isinstance(item, dict) or item.get("status") not in ("missing", "working")
                or not isinstance(item.get("name"), str) or not item["name"].strip()):
            raise ValueError("Each example needs a name and status of missing or working")
    payload = {"addresses": addresses,
               "examples": [{"status": x["status"], "name": x["name"].strip()} for x in examples]}
    encoded = base64.b64encode(json.dumps(payload).encode()).decode("ascii")
    return QUERY.replace("__CASE__", encoded)


if __name__ == "__main__":
    try:
        print(render(json.load(sys.stdin)))
    except (ValueError, TypeError) as error:
        sys.exit(f"Invalid case input: {error}")
