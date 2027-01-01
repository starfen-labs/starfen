// The picture that the Personal Agent drew of itself. It is markup from an agent, so the page only
// ever shows it in an `img`: there it runs nothing and loads nothing.

const opening = '<svg class="';

/** The picture in a mood, whose name it gets as a class. */
export const dressed = (svg: string, mood: string): string => `<svg xmlns="http://www.w3.org/2000/svg" class="${mood} ${svg.slice(opening.length)}`;

/** The same, and nothing in it moves. */
export const held = (svg: string): string =>
  svg.replaceAll(/<(animate|animateTransform|animateMotion|set)\b[^>]*?(?:\/>|>[\s\S]*?<\/\1>)/g, "").replace(/<\/svg>\s*$/, "<style>*{animation-play-state:paused!important}</style></svg>");

/** An address that an `img` can show. */
export const address = (svg: string): string => `data:image/svg+xml,${encodeURIComponent(svg)}`;
