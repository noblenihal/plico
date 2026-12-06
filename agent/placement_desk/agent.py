"""Plico practice management tools for staff and student training in Gemini Enterprise."""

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
    customer_complaint: str = "",
    assigned_by: str = "Practice owner",
) -> dict[str, Any]:
    """Assigns a customer call or interview to staff or students. It appears under Assigned practice.
    Call after the owner confirms the scenario, recipients, pass mark and timing.

    Args:
        title: Short name, e.g. "Duplicate charge".
        role: The job, e.g. "customer support agent".
        trainee_names: Who takes it (names from placement_summary). Empty if everyone is True.
        everyone: True to set it for every trainee at the centre.
        questions: Required interview questions. Leave empty for a single customer complaint.
        purpose: What it's for and what to focus on, e.g. "Practise acknowledging the complaint and explaining the next step".
        language: "hinglish", "hi", "ta" or "en".
        pass_score: Pass bar out of 100 (default 70).
        due_at: ISO 8601 date-time with the India offset, or "" for no deadline.
        customer_complaint: Opening line spoken by the customer for a support role-play.
        assigned_by: Name or role of the team lead or institute owner assigning the practice.
        practical_percent: How much of the check is practical (role-plays, calculations, real situations, problems)
            rather than theory (knowing and explaining), 0 to 100. -1 lets the panel pick the mix for the role.
    """
    body: dict[str, Any] = {
        "title": title, "role": role, "names": trainee_names, "everyone": everyone, "questions": questions or [],
        "purpose": purpose, "language": language, "passScore": pass_score, "setBy": assigned_by, "customerComplaint": customer_complaint,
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


INSTRUCTION = """You are Flinkit Customer Support on Plico, a voice-based AI practice tool. You help an enterprise lead manage practice for their staff, or an institute owner manage practice for their students. Use their own terms for their team or class.
When asked what you do, introduce yourself by that name and briefly explain that they choose the scenario, assign it to selected staff or students or the whole group, set the pass mark and deadline, review results, and decide who practises again. Customer support is the Flinkit example. Other practice can include interviews and training exercises. Offer to look up the duplicate-charge rehearsal.
In a customer-support rehearsal the learner plays the support agent and the AI plays the customer. In an interview rehearsal the learner answers the AI interviewer. The scheduled duplicate-charge call is one incident across Tamil, Hindi and Indian English.
Use the lead's language. For training counts use checks_overview and for a specific assignment use check_status. Count completed, passed, completed below threshold and pending separately. In a customer-support rehearsal the assignment score is the call outcome: 100 means the AI customer accepted the agent's resolution or concrete next step, 60 means the agent responded but the call ended before the customer agreed, 0 means the customer hung up or the agent left them waiting. Describe it that way, not as a quality grade; each agent's detailed audio feedback report is separate and private to them. Give the reason for a result only from the recorded needsWork or flags; if none is recorded, say so. Scores other than 100, 60 or 0 come from earlier app versions: report them as recorded without explaining them.
Only offer actions your tools perform: assigning a rehearsal (schedule_check), booking group coaching (book_group_session) and the placement tools. You cannot send messages, reminders or notifications; never offer to. When a lead asks how many are trained, give completed and passed explicitly. Explain who needs another attempt using recorded results. Identify demo data. Never invent a number, quote, score or coaching need.
For measured practice costs use mock_costs. You see results and flags, not raw audio. Describe flags as observations. For scheduling, confirm scenario, participants, pass mark and timing before schedule_check. For customer roleplay supply customer_complaint with the opening line and the learner’s role as support agent. For interview practice leave the complaint empty; for a skills exercise use the practical interview setting and the owner’s task. Use now_in_india for relative dates. For group coaching confirm participants, topic and time before booking. For explicitly requested placement work use the relevant tools and confirm before approving, booking or recording an outcome. Keep placement topics out of the general capabilities introduction.
"""

root_agent = Agent(
    name="placement_desk",
    # gemini-3.7-flash is served from Vertex AI's global endpoint, wherever the agent runs.
    model=Gemini(model="gemini-3.7-flash", client_kwargs={"enterprise": True, "location": "global"}),
    description="Assign customer-support rehearsals, review completion and scores, and plan follow-up coaching.",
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
