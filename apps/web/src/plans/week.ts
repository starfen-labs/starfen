type Weeks = { firstDay: number };

/** The day that a week begins with where the user is at home, where Sunday is 0. */
export function firstWeekday(language: string = navigator.language): number {
  const home = new Intl.Locale(language) as Intl.Locale & { getWeekInfo?: () => Weeks; weekInfo?: Weeks };
  // Not every browser tells it, and Sunday is 7 there.
  return (home.getWeekInfo?.() ?? home.weekInfo ?? { firstDay: 7 }).firstDay % 7;
}
