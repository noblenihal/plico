import { describe, expect, it } from "vitest";
import { AttemptLimiter, reviewLoginMatches } from "./reviewLogin.js";

const account = { email: "review@classclass.live", password: "long-random-secret" };

describe("reviewer sign-in", () => {
  it("accepts only the exact email and password", () => {
    expect(reviewLoginMatches({ email: "review@classclass.live", password: "long-random-secret" }, account)).toBe(true);
    expect(reviewLoginMatches({ email: " Review@ClassClass.live ", password: "long-random-secret" }, account)).toBe(true);
    expect(reviewLoginMatches({ email: "review@classclass.live", password: "long-random-secreT" }, account)).toBe(false);
    expect(reviewLoginMatches({ email: "someone@gmail.com", password: "long-random-secret" }, account)).toBe(false);
    expect(reviewLoginMatches({ email: "review@classclass.live", password: "" }, account)).toBe(false);
  });

  it("is off when no account is configured", () => {
    expect(reviewLoginMatches({ email: "", password: "" }, { email: "", password: "" })).toBe(false);
    expect(reviewLoginMatches({ email: "review@classclass.live", password: "x" }, { email: "review@classclass.live", password: "" })).toBe(false);
  });

  it("limits attempts per caller, then lets them try again later", () => {
    const limit = new AttemptLimiter(3, 1000);
    expect([1, 2, 3].map(() => limit.allow("ip1", 0))).toEqual([true, true, true]);
    expect(limit.allow("ip1", 10)).toBe(false);
    expect(limit.allow("ip2", 10)).toBe(true); // others aren't affected
    expect(limit.allow("ip1", 1001)).toBe(true); // window over
  });
});
