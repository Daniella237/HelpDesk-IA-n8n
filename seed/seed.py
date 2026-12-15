"""Seed the HelpDesk IA Baserow database (replayable).

Runs automatically with:  docker compose up -d   (create if missing, keep existing data)
Rebuild the demo data:    docker compose run --rm seed --reset   then   docker compose restart n8n

What it does:
  1. creates the Baserow admin account (or logs in if it already exists)
  2. creates the workspace and the database
  3. creates the 7 tables, their fields and relations
  4. loads seed/data.json
  5. writes the table ids and the API token to /runtime/baserow.env (shared Docker volume read
     by n8n) and to .env when it exists

Standard library only. Business lists (categories, priorities, SLA) come from .env.example / .env.
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone

BASE_URL = os.environ.get("BASEROW_URL", "http://baserow").rstrip("/")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENV_FILE = os.path.join(ROOT, ".env")
DATA_FILE = os.path.join(ROOT, "seed", "data.json")


def env(key):
    value = os.environ.get(key)
    if value is None or value == "":
        sys.exit(f"Missing variable {key} in .env")
    return value


def env_list(key):
    return [v.strip() for v in env(key).split(",") if v.strip()]


CATEGORIES = env_list("HELPDESK_CATEGORIES")
PRIORITIES = env_list("HELPDESK_PRIORITIES")
SKILLS = [c for c in CATEGORIES if c != env("HELPDESK_FALLBACK_CATEGORY")]
MANUAL_REVIEW_TAG = env("HELPDESK_MANUAL_REVIEW_TAG")
SLA_HOURS = {p: float(env(f"HELPDESK_SLA_HOURS_{p}")) for p in PRIORITIES}

TICKET_STATUSES = ["new", "pending", "late", "resolved", "closed"]
OPEN_STATUSES = ["new", "pending", "late"]
REPLY_STATUSES = ["draft", "approved", "rejected", "sent"]
AUDIT_ACTIONS = ["triaged", "ai_error", "duplicate_updated", "reply_drafted", "reply_approved",
                 "reply_rejected", "reply_sent", "sla_reminder", "weekly_report", "workflow_error"]
OUTCOMES = ["success", "failure"]
URGENCIES = ["low", "medium", "high", "critical"]
COLORS = ["blue", "green", "orange", "red", "dark-blue", "dark-green", "dark-orange", "dark-red",
          "light-blue", "light-green", "light-orange", "light-red", "gray", "dark-gray"]

DATETIME = {"type": "date", "date_include_time": True, "date_format": "ISO", "date_time_format": "24",
            "date_show_tzinfo": True, "date_force_timezone": env("TIMEZONE")}


# ---------------------------------------------------------------- HTTP helpers
class Api:
    def __init__(self):
        self.token = None

    def call(self, method, path, body=None, expected=(200, 201, 204)):
        headers = {"Content-Type": "application/json"}
        if self.token:
            headers["Authorization"] = f"JWT {self.token}"
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(BASE_URL + path, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                raw = response.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")[:500]
            if error.code in expected:
                return None
            raise RuntimeError(f"{method} {path} -> {error.code}: {detail}") from None


def wait_for_baserow(api, timeout_minutes=20):
    """The very first start of Baserow (database migrations) can take more than 5 minutes."""
    started = time.time()
    while time.time() - started < timeout_minutes * 60:
        try:
            api.call("GET", "/api/settings/")
            print(f"- Baserow is reachable ({BASE_URL})")
            return
        except Exception:
            elapsed = int(time.time() - started)
            if elapsed % 60 < 5:
                print(f"- Waiting for Baserow to be ready ({elapsed // 60} min)...")
            time.sleep(5)
    sys.exit(f"Baserow is not reachable at {BASE_URL} after {timeout_minutes} minutes")


def authenticate(api):
    credentials = {"email": env("BASEROW_ADMIN_EMAIL"), "password": env("BASEROW_ADMIN_PASSWORD")}
    try:
        result = api.call("POST", "/api/user/token-auth/", credentials)
        print("- Logged in as", credentials["email"])
    except RuntimeError:
        result = api.call("POST", "/api/user/", {**credentials, "name": env("BASEROW_ADMIN_NAME"),
                                                 "authenticate": True})
        print("- Admin account created:", credentials["email"])
    api.token = result.get("access_token") or result.get("token")


def options(values):
    return [{"value": v, "color": COLORS[i % len(COLORS)]} for i, v in enumerate(values)]


# ---------------------------------------------------------------- schema
def create_table(api, database_id, name, primary_field):
    table = api.call("POST", f"/api/database/tables/database/{database_id}/",
                     {"name": name, "data": [[primary_field]], "first_row_header": True})
    print(f"- Table {name} (id {table['id']})")
    return table["id"]


def add_field(api, table_id, name, field_type=None, **extra):
    body = {"name": name, **({"type": field_type} if field_type else {}), **extra}
    return api.call("POST", f"/api/database/fields/table/{table_id}/", body)


def select_ids(field):
    """Map option value -> option id for single / multiple select fields."""
    return {o["value"]: o["id"] for o in field["select_options"]}


# Fields added after the first version of the schema: created on an existing database too,
# so that "docker compose up -d" upgrades an installation without --reset.
LATER_FIELDS = {"Tickets": [("sla_warning_sent_at", DATETIME)]}


def ensure_later_fields(api, tables):
    for table_name, fields in LATER_FIELDS.items():
        table_id = tables.get(table_name)
        if not table_id:
            continue
        existing = {f["name"] for f in api.call("GET", f"/api/database/fields/table/{table_id}/")}
        for name, definition in fields:
            if name not in existing:
                add_field(api, table_id, name, **definition)
                print(f"- Field {table_name}.{name} added")


def build_schema(api, database_id):
    t, f = {}, {}

    t["collaborators"] = create_table(api, database_id, "Collaborators", "email")
    primary = api.call("GET", f"/api/database/fields/table/{t['collaborators']}/")[0]
    api.call("PATCH", f"/api/database/fields/{primary['id']}/", {"type": "email"})
    for name in ["first_name", "last_name", "team", "site", "role"]:
        add_field(api, t["collaborators"], name, "text")

    t["technicians"] = create_table(api, database_id, "Technicians", "name")
    add_field(api, t["technicians"], "email", "email")
    f["skills"] = add_field(api, t["technicians"], "skills", "multiple_select", select_options=options(SKILLS))
    add_field(api, t["technicians"], "open_tickets", "number", number_decimal_places=0)
    add_field(api, t["technicians"], "available", "boolean")

    t["tickets"] = create_table(api, database_id, "Tickets", "reference")
    add_field(api, t["tickets"], "subject", "text")
    add_field(api, t["tickets"], "description", "long_text")
    f["category"] = add_field(api, t["tickets"], "category", "single_select", select_options=options(CATEGORIES))
    f["priority"] = add_field(api, t["tickets"], "priority", "single_select", select_options=options(PRIORITIES))
    f["status"] = add_field(api, t["tickets"], "status", "single_select", select_options=options(TICKET_STATUSES))
    f["tags"] = add_field(api, t["tickets"], "tags", "multiple_select",
                          select_options=options([MANUAL_REVIEW_TAG, "duplicate", "ai_fallback"]))
    add_field(api, t["tickets"], "collaborator", "link_row", link_row_table_id=t["collaborators"], has_related_field=True)
    add_field(api, t["tickets"], "technician", "link_row", link_row_table_id=t["technicians"], has_related_field=True)
    f["urgency"] = add_field(api, t["tickets"], "declared_urgency", "single_select", select_options=options(URGENCIES))
    add_field(api, t["tickets"], "confidence", "number", number_decimal_places=2)
    add_field(api, t["tickets"], "ai_summary", "long_text")
    add_field(api, t["tickets"], "dedup_key", "text")
    add_field(api, t["tickets"], "created_at", **DATETIME)
    add_field(api, t["tickets"], "updated_at", **DATETIME)
    add_field(api, t["tickets"], "sla_due_at", **DATETIME)
    add_field(api, t["tickets"], "sla_warning_sent_at", **DATETIME)

    t["replies"] = create_table(api, database_id, "Replies", "reply_ref")
    add_field(api, t["replies"], "ticket", "link_row", link_row_table_id=t["tickets"], has_related_field=True)
    add_field(api, t["replies"], "content", "long_text")
    add_field(api, t["replies"], "sources", "long_text")
    add_field(api, t["replies"], "status", "single_select", select_options=options(REPLY_STATUSES))
    add_field(api, t["replies"], "created_at", **DATETIME)
    add_field(api, t["replies"], "validated_by", "text")
    add_field(api, t["replies"], "validated_at", **DATETIME)

    t["knowledgebase"] = create_table(api, database_id, "KnowledgeBase", "title")
    f["kb_category"] = add_field(api, t["knowledgebase"], "category", "single_select", select_options=options(CATEGORIES))
    add_field(api, t["knowledgebase"], "content", "long_text")
    add_field(api, t["knowledgebase"], "keywords", "text")
    add_field(api, t["knowledgebase"], "updated_at", **DATETIME)

    t["auditlog"] = create_table(api, database_id, "AuditLog", "event_ref")
    add_field(api, t["auditlog"], "timestamp", **DATETIME)
    add_field(api, t["auditlog"], "ticket", "link_row", link_row_table_id=t["tickets"], has_related_field=True)
    add_field(api, t["auditlog"], "action", "single_select", select_options=options(AUDIT_ACTIONS))
    add_field(api, t["auditlog"], "details", "long_text")
    add_field(api, t["auditlog"], "outcome", "single_select", select_options=options(OUTCOMES))
    add_field(api, t["auditlog"], "workflow", "text")
    add_field(api, t["auditlog"], "execution_id", "text")

    t["weeklyreports"] = create_table(api, database_id, "WeeklyReports", "week")
    add_field(api, t["weeklyreports"], "period_start", **DATETIME)
    add_field(api, t["weeklyreports"], "period_end", **DATETIME)
    add_field(api, t["weeklyreports"], "total_tickets", "number", number_decimal_places=0)
    add_field(api, t["weeklyreports"], "stats", "long_text")
    add_field(api, t["weeklyreports"], "report", "long_text")
    add_field(api, t["weeklyreports"], "created_at", **DATETIME)

    return t, f


# ---------------------------------------------------------------- data
def insert_rows(api, table_id, rows):
    created = []
    for i in range(0, len(rows), 100):
        result = api.call("POST", f"/api/database/rows/table/{table_id}/batch/?user_field_names=true",
                          {"items": rows[i:i + 100]})
        created.extend(result["items"])
    return created


def iso(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def load_data(api, t, f):
    data = json.load(open(DATA_FILE, encoding="utf-8"))
    now = datetime.now(timezone.utc)

    collaborators = insert_rows(api, t["collaborators"], data["collaborators"])
    collaborator_ids = {r["email"]: r["id"] for r in collaborators}

    open_count = {}
    for ticket in data["tickets"]:
        if ticket["technician"] and ticket["status"] in OPEN_STATUSES:
            open_count[ticket["technician"]] = open_count.get(ticket["technician"], 0) + 1

    skills = select_ids(f["skills"])
    technicians = insert_rows(api, t["technicians"], [
        {"name": tech["name"], "email": tech["email"], "available": tech["available"],
         "skills": [skills[s] for s in tech["skills"]], "open_tickets": open_count.get(tech["name"], 0)}
        for tech in data["technicians"]])
    technician_ids = {r["name"]: r["id"] for r in technicians}

    kb_category = select_ids(f["kb_category"])
    insert_rows(api, t["knowledgebase"], [
        {**article, "category": kb_category[article["category"]], "updated_at": iso(now)}
        for article in data["knowledge_base"]])

    category, priority = select_ids(f["category"]), select_ids(f["priority"])
    status, tags, urgency = select_ids(f["status"]), select_ids(f["tags"]), select_ids(f["urgency"])
    rows = []
    for ticket in data["tickets"]:
        created_at = now - timedelta(hours=ticket["created_hours_ago"])
        rows.append({
            "reference": ticket["reference"],
            "subject": ticket["subject"],
            "description": ticket["description"],
            "category": category[ticket["category"]],
            "priority": priority[ticket["priority"]],
            "status": status[ticket["status"]],
            "tags": [tags[tag] for tag in ticket.get("tags", [])],
            "collaborator": [collaborator_ids[ticket["collaborator"]]],
            "technician": [technician_ids[ticket["technician"]]] if ticket["technician"] else [],
            "declared_urgency": urgency[ticket["declared_urgency"]],
            "confidence": ticket["confidence"],
            "dedup_key": f"{ticket['collaborator']}|{ticket['subject'].strip().lower()}|{created_at:%Y-%m-%d}",
            "created_at": iso(created_at),
            "updated_at": iso(created_at),
            "sla_due_at": iso(created_at + timedelta(hours=SLA_HOURS[ticket["priority"]])),
        })
    insert_rows(api, t["tickets"], rows)

    print(f"- Rows: {len(collaborators)} collaborators, {len(technicians)} technicians, "
          f"{len(data['knowledge_base'])} articles, {len(rows)} tickets")


# ---------------------------------------------------------------- .env
TABLE_NAMES = {"collaborators": "Collaborators", "technicians": "Technicians", "tickets": "Tickets",
               "replies": "Replies", "knowledgebase": "KnowledgeBase", "auditlog": "AuditLog",
               "weeklyreports": "WeeklyReports"}


def ensure_api_token(api, workspace_id):
    """Database token used by the n8n credential 'Baserow Token' (full CRUD on the workspace)."""
    token_name = "n8n"
    token = next((t for t in api.call("GET", "/api/database/tokens/")
                  if t["name"] == token_name and t["workspace"] == workspace_id), None)
    if token is None:
        token = api.call("POST", "/api/database/tokens/", {"name": token_name, "workspace": workspace_id})
        print("- API token created for n8n")
    return token["key"]


def write_env(database_id, table_ids, api_token):
    values = {f"BASEROW_TABLE_{key.upper()}": table_id for key, table_id in table_ids.items()}
    values["BASEROW_DATABASE_ID"] = database_id
    values["BASEROW_API_TOKEN"] = api_token

    # Shared Docker volume read by n8n-init and n8n at start-up (see docker-compose.yml)
    runtime_file = os.environ.get("RUNTIME_ENV_FILE")
    if runtime_file:
        with open(runtime_file, "w", encoding="utf-8", newline="\n") as handle:
            handle.write("".join(f"{name}={value}\n" for name, value in values.items()))
        print(f"- Written to {runtime_file} (read by n8n at start-up)")

    # Also kept in .env when it exists, for the helper scripts run on the host
    if not os.path.exists(ENV_FILE):
        return
    content = open(ENV_FILE, encoding="utf-8").read()
    for name, value in values.items():
        line = f"{name}={value}"
        if re.search(rf"^{name}=.*$", content, flags=re.M):
            content = re.sub(rf"^{name}=.*$", line, content, flags=re.M)
        else:
            content = content.rstrip("\n") + f"\n{line}\n"
    with open(ENV_FILE, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(content)
    print(f"- Written to .env: database={database_id}, API token, tables "
          + ", ".join(f"{k}={v}" for k, v in table_ids.items()))


# ---------------------------------------------------------------- main
def main():
    reset = "--reset" in sys.argv
    api = Api()
    wait_for_baserow(api)
    authenticate(api)

    workspace_name, database_name = env("BASEROW_WORKSPACE_NAME"), env("BASEROW_DATABASE_NAME")
    workspace = next((w for w in api.call("GET", "/api/workspaces/") if w["name"] == workspace_name), None)
    if workspace is None:
        workspace = api.call("POST", "/api/workspaces/", {"name": workspace_name})
        print("- Workspace created:", workspace_name)

    applications = api.call("GET", f"/api/applications/workspace/{workspace['id']}/")
    database = next((a for a in applications if a["type"] == "database" and a["name"] == database_name), None)

    if database and not reset:
        listed = api.call("GET", f"/api/database/tables/database/{database['id']}/") or []
        tables = {tb["name"]: tb["id"] for tb in listed}
        if set(TABLE_NAMES.values()).issubset(tables):
            print(f"- Database '{database_name}' already exists: nothing recreated (use --reset to rebuild it)")
            ensure_later_fields(api, tables)
            write_env(database["id"], {key: tables[name] for key, name in TABLE_NAMES.items()},
                      ensure_api_token(api, workspace["id"]))
            return
        print(f"- Database '{database_name}' is incomplete: rebuilding it")
        api.call("DELETE", f"/api/applications/{database['id']}/")
        database = None

    if database:
        api.call("DELETE", f"/api/applications/{database['id']}/")
        print(f"- Database '{database_name}' deleted (--reset)")

    database = api.call("POST", f"/api/applications/workspace/{workspace['id']}/",
                        {"name": database_name, "type": "database"})
    print(f"- Database '{database_name}' created (id {database['id']})")
    table_ids, fields = build_schema(api, database["id"])
    load_data(api, table_ids, fields)
    write_env(database["id"], table_ids, ensure_api_token(api, workspace["id"]))
    print("Seed done. If n8n is already running, restart it to read the new ids:  docker compose restart n8n")


if __name__ == "__main__":
    main()
