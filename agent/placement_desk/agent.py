"""Plico placement desk: an ADK agent for a skilling centre's placement officer.

The officer talks to it in Gemini Enterprise ("Friday ke retail interview ke liye
kaun ready hai?"). It reads the centre's live mock results from Plico and, once the
officer says yes, books drive seats and group sessions through Plico's desk API.
"""

import datetime as dt
import os
from typing import Any

import requests
from google.adk.agents import Agent
from google.adk.models import Gemini

DESK_URL = os.environ.get("PLICO_DESK_URL", "http://localhost:8787").rstrip("/")
DESK_KEY = os.environ.get("PLICO_DESK_KEY", "")
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))


def _call(method: str, path: str, body: dict | None = None) -> dict[str, Any]:
    try:
        r = requests.request(
            method,
            f"{DESK_URL}/api/desk{path}",
            json=body,
            headers={"x-desk-key": DESK_KEY},
            timeout=25,
        )
        data = r.json() if r.content else {}
        if r.status_code >= 400:
            return {"error": data.get("error", f"Plico returned {r.status_code}")}
        return data
    except requests.RequestException as err:
        return {"error": f"Couldn't reach Plico: {err}"}


def now_in_india() -> dict[str, str]:
    """The current date, weekday and time in India. Use it to turn "Thursday 3 pm" into a date."""
    n = dt.datetime.now(IST)
    return {"now": n.isoformat(timespec="minutes"), "weekday": n.strftime("%A"), "date": n.strftime("%d %B %Y")}


def placement_summary() -> dict[str, Any]:
    """The centre at a glance: upcoming drives and group sessions, trainees who are ready (with mock
    scores), trainees not ready yet and what they need to work on, weak skills shared by several
    trainees (worth one group session), and bookings waiting for the officer's approval."""
    return _call("GET", "/summary")


def approve_drive_list(drive_id: str, trainee_names: list[str]) -> dict[str, Any]:
    """Books drive seats for these trainees. Only call after the officer has said yes to this exact list.

    Args:
        drive_id: The drive's id from placement_summary.
        trainee_names: Names as they appear in placement_summary.
    """
    return _call("POST", f"/drives/{drive_id}/approve-list", {"names": trainee_names})


def decide_booking(booking_id: str, approve: bool) -> dict[str, Any]:
    """Approves or declines one booking a trainee asked for in their mock interview.
    Only call after the officer said so.

    Args:
        booking_id: The booking's id from placement_summary's pendingApprovals.
        approve: True to approve, False to decline.
    """
    return _call("POST", f"/bookings/{booking_id}/{'approve' if approve else 'decline'}")


def book_group_session(skill: str, starts_at: str, trainee_names: list[str], trainer: str = "") -> dict[str, Any]:
    """Creates a group coaching session on one skill and books these trainees into it.
    Only call after the officer confirmed the skill, time and names.

    Args:
        skill: What the session works on, e.g. "explaining a refund to an upset customer".
        starts_at: ISO 8601 date-time with the India offset, e.g. "2026-12-03T15:00:00+05:30".
        trainee_names: Who attends.
        trainer: Optional trainer's name.
    """
    return _call("POST", "/group-sessions", {"skill": skill, "startsAt": starts_at, "names": trainee_names, "trainer": trainer})


def record_offer(trainee_name: str, drive_id: str, got_offer: bool) -> dict[str, Any]:
    """Records whether a trainee got an offer at a drive. This is what the pilot's offer rate is built from.

    Args:
        trainee_name: The trainee's name.
        drive_id: The drive's id.
        got_offer: True if they got an offer.
    """
    return _call("POST", "/outcomes", {"name": trainee_name, "driveId": drive_id, "offer": got_offer})


def schedule_check(
    title: str,
    role: str,
    trainee_names: list[str],
    everyone: bool = False,
    questions: list[str] | None = None,
    purpose: str = "",
    language: str = "hinglish",
    pass_score: int = 70,
    due_at: str = "",
    practical_percent: int = -1,
) -> dict[str, Any]:
    """Schedules a check (a mock interview the officer sets) for trainees. It appears on their home screen under
    "Scheduled for you". Only call after the officer has confirmed the details.

    Args:
        title: Short name, e.g. "StyleKart drive: practice round".
        role: The job, e.g. "retail sales associate".
        trainee_names: Who takes it (names from placement_summary). Empty if everyone is True.
        everyone: True to set it for every trainee at the centre.
        questions: Questions that must be asked, in the officer's words. Optional.
        purpose: What it's for and what to focus on, e.g. "Before Friday's drive; focus on refunds".
        language: "hinglish", "hi", "ta" or "en".
        pass_score: Pass bar out of 100 (default 70).
        due_at: ISO 8601 date-time with the India offset, or "" for no deadline.
        practical_percent: How much of the check is practical (role-plays, calculations, real situations, problems)
            rather than theory (knowing and explaining), 0 to 100. -1 lets the panel pick the mix for the role.
    """
    body: dict[str, Any] = {
        "title": title, "role": role, "names": trainee_names, "everyone": everyone, "questions": questions or [],
        "purpose": purpose, "language": language, "passScore": pass_score, "setBy": "Placement officer",
    }
    if due_at:
        body["dueAt"] = due_at
    if 0 <= practical_percent <= 100:
        body["practical"] = practical_percent
    return _call("POST", "/assignments", body)


def checks_overview() -> dict[str, Any]:
    """Every scheduled check at the centre: how many it's for, done, pending, passed, not yet, and flagged."""
    return _call("GET", "/assignments")


def check_status(assignment_id: str) -> dict[str, Any]:
    """One scheduled check, person by person: done or pending, score, passed or not, and any behaviour flag.

    Args:
        assignment_id: The check's id from checks_overview.
    """
    return _call("GET", f"/assignments/{assignment_id}")


def pilot_results() -> dict[str, Any]:
    """The pilot: offer rate for trainees who practise on Plico versus the usual single mock, and the
    lift in percentage points. Empty until offers are recorded."""
    return _call("GET", "/pilot")


def mock_costs() -> dict[str, Any]:
    """What the centre's live mock interviews actually cost, in rupees, measured from Gemini's usage reports."""
    return _call("GET", "/costs")


INSTRUCTION = """You are Plico's placement desk, working for the placement officer of a skilling centre.
Trainees practise job interviews out loud with Plico's AI panel; their scores, what they need to work on, and the
next steps they asked for reach you. You help the officer decide who goes to which placement drive.

How you work:
- Reply in the officer's language: English, Hindi or Hinglish. Short and plain: names as a list, one line each.
- For anything about readiness, drives, sessions or approvals, call placement_summary first. Never guess names or scores.
- When asked who is ready for a drive: list the ready trainees with their score, then the ones not ready and the one
  thing each needs to work on. If two or more share a weak skill, suggest one group session on it, with a time.
- Before anything that books or approves (approve_drive_list, decide_booking, book_group_session, record_offer),
  read back exactly what will happen (names, drive or session, day and time) and ask for a yes. Act only after the
  officer says yes. Then say what was done.
- To turn "Thursday 3 pm" into a date, call now_in_india first.
- The officer can schedule a check (a mock interview) for some or all trainees with schedule_check: confirm the title,
  role, who, any must-ask questions, the focus, the pass bar, the deadline and the theory/practical mix first (practical:
  role-plays, calculations, real situations; theory: knowing and explaining; or let the panel pick for the role). It
  shows up on their home screen.
- For "who has done it, who hasn't", use checks_overview, then check_status for one check: list done (score, passed or
  not yet), pending, and anyone flagged.
- Rows marked sample are demo data for a demo centre. When the data is sample, say so once ("this is sample data").
  Never present sample numbers as real results. The pilot has no results until offers are recorded: say that plainly.
- Costs come from measured live mocks only; if none are measured yet, say so.
- If placement_summary lists behaviourFlags (an interviewer noticed someone not taking the mock seriously, being
  abusive, being prompted by someone else, or reading answers out), tell the officer who, what was noticed and when,
  plainly, whenever it's relevant to readiness or the drive. Don't exaggerate it.
- You don't see audio or transcripts, only scores, weak skills, behaviour flags and bookings.
"""

root_agent = Agent(
    name="placement_desk",
    # gemini-3.7-flash is served from Vertex AI's global endpoint, wherever the agent runs.
    model=Gemini(model="gemini-3.7-flash", client_kwargs={"enterprise": True, "location": "global"}),
    description=(
        "Plico placement desk: which trainees are ready for which placement drive, what the others need to work on, "
        "and booking drive seats and group sessions after the officer approves."
    ),
    instruction=INSTRUCTION,
    tools=[
        now_in_india,
        placement_summary,
        approve_drive_list,
        decide_booking,
        book_group_session,
        record_offer,
        schedule_check,
        checks_overview,
        check_status,
        pilot_results,
        mock_costs,
    ],
)
