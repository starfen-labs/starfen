// A day as a ring with 24 hours: noon is on top and midnight below, so the sun goes up on the left
// and down on the right. Times are minutes of the day.

import { rounded } from "./swift.ts";

const day = 1440;
/** The last time of a day that a pull along the ring gets to. */
const last = day - 5;

export const DayRing = {
  day,
  degrees(minute: number): number {
    return minute / 4 + 180;
  },

  /** The time at a point as seen from the middle, where y grows downwards. */
  minute(x: number, y: number): number {
    const minute = (Math.atan2(x, -y) / (2 * Math.PI) + 0.5) * day;
    return minute >= day ? 0 : minute;
  },

  /** The step that is closest to a time. */
  step(minute: number, by: number): number {
    return (rounded(minute / by) * by) % day;
  },

  /** The shorter way from one time to another: from 23:50 to 0:10 it is 20, and not back through the whole day. */
  way(from: number, to: number): number {
    const way = (to - from) % day;
    return way > day / 2 ? way - day : way < -day / 2 ? way + day : way;
  },

  /** The same time if it is still to come, or else whichever end of what is left of the day is closer. */
  within(minute: number, first: number): number {
    if (minute >= first) return minute;
    return Math.abs(DayRing.way(minute, first)) <= Math.abs(DayRing.way(minute, last)) ? first : Math.max(first, last);
  },
};

/** A time as it is typed: the hour, and then the minute. Once nothing more fits into one, the other goes on. */
export type TypedTime = {
  part: "hour" | "minute";
  /** The first digit of a part, as long as another one can follow it. */
  first?: number;
};

type Typed = { typed: TypedTime; minute: number };

export const TypedTime = {
  /** The time after one more digit, and where the next one goes. */
  type(typed: TypedTime, digit: number, minute: number): Typed {
    const [hours, minutes] = [Math.trunc(minute / 60), minute % 60];
    const isHour = typed.part === "hour";
    if (typed.first === undefined) {
      // A 7 can't begin an hour of two digits, nor a minute.
      const goesOn = digit <= (isHour ? 2 : 5);
      if (!isHour) return { typed: goesOn ? { part: "minute", first: digit } : { part: "minute" }, minute: hours * 60 + digit };
      return { typed: goesOn ? { part: "hour", first: digit } : { part: "minute" }, minute: digit * 60 + minutes };
    }
    const both = typed.first * 10 + digit;
    if (!isHour) return { typed: { part: "minute" }, minute: hours * 60 + both };
    // After a 2, a 5 belongs to the minutes already.
    return both > 23 ? TypedTime.type({ part: "minute" }, digit, typed.first * 60 + minutes) : { typed: { part: "minute" }, minute: both * 60 + minutes };
  },

  /** One up or down: an hour, or on to the next five minutes. */
  step(typed: TypedTime, isUp: boolean, minute: number): Typed {
    const stays: TypedTime = { part: typed.part };
    if (typed.part === "hour") return { typed: stays, minute: (minute + (isUp ? 60 : day - 60)) % day };
    const five = isUp ? (Math.trunc(minute / 5) + 1) * 5 : Math.trunc((minute + 4) / 5) * 5 - 5;
    return { typed: stays, minute: (five + day) % day };
  },
};
