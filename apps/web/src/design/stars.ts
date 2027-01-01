// Stars: the same 150 on every 560 points, as in the Mac app. They're only seen at night.

/** One tile of the sky as a picture for CSS, drawn once. */
export function stars(): string {
  let seed = 7;
  const next = () => (seed = (seed * 16807) % 2_147_483_647) / 2_147_483_647;
  const tints = ["#fff", "#cfe9ff", "#e6dcff"];
  let dots = "";
  for (let index = 0; index < 150; index++) {
    const radius = next() * 1.1 + 0.25;
    const alpha = next() * 0.7 + 0.15;
    const [x, y] = [next() * 560, next() * 560];
    dots += `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="${radius.toFixed(2)}" fill="${tints[index % 3]}" opacity="${alpha.toFixed(2)}"/>`;
  }
  const picture = `<svg xmlns="http://www.w3.org/2000/svg" width="560" height="560">${dots}</svg>`;
  return `url("data:image/svg+xml,${encodeURIComponent(picture)}")`;
}
