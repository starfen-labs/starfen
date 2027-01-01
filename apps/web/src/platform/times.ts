/** A time as the styles tell it, in milliseconds. The build tells it in seconds where that is shorter to write. */
export const milliseconds = (told: string): number => (Number.parseFloat(told) || 0) * (/[\d.]s\s*$/.test(told) ? 1000 : 1);
