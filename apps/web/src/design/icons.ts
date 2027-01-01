// The app's own small signs, drawn on a square of 24 with one line weight. What stands between
// the tags of an <svg> is here; Icon.tsx draws it.

const signs = {
  // Places
  talk: '<path d="M5 7.2A3.2 3.2 0 0 1 8.2 4h7.6A3.2 3.2 0 0 1 19 7.2v5.1a3.2 3.2 0 0 1-3.2 3.2h-4.3L7.4 19v-3.6A3.2 3.2 0 0 1 5 12.3z"/>',
  work: '<rect x="3.5" y="5" width="7.2" height="14" rx="2.2"/><rect x="13.3" y="5" width="7.2" height="14" rx="2.2"/>',
  files: '<path d="M3.5 8.2A2.2 2.2 0 0 1 5.7 6h3.5l2 2.2h7.1a2.2 2.2 0 0 1 2.2 2.2v5.9a2.2 2.2 0 0 1-2.2 2.2H5.7a2.2 2.2 0 0 1-2.2-2.2z"/>',
  sky: '<path d="M2.5 17.5h19"/><path d="M6 17.5a6 6 0 0 1 12 0"/><path d="M12 5.5v2M5.2 8.7l1.4 1.4M18.8 8.7l-1.4 1.4"/>',
  settings: '<path d="M4 8h8M16.5 8H20M4 16h3.5M12 16h8"/><circle cx="14.2" cy="8" r="2.2"/><circle cx="9.8" cy="16" r="2.2"/>',

  // What a hand does
  play: '<path d="M8.6 6.2v11.6l9.6-5.8z" fill="currentColor"/>',
  pause: '<path d="M9 6.6v10.8M15 6.6v10.8" stroke-width="3"/>',
  power: '<path d="M12 4v7.4M7.4 7.2a6.9 6.9 0 1 0 9.2 0"/>',
  cursor: '<path d="M6.2 4.8 18.6 10l-5.2 2.1-2.2 5.3z"/>',
  expand: '<path d="M14.2 4.8h5v5M9.8 19.2h-5v-5M18.8 5.2l-5.4 5.4M5.2 18.8l5.4-5.4"/>',
  shrink: '<path d="M18.8 10.2h-5v-5M5.2 13.8h5v5M14.2 9.8l5.4-5.4M9.8 14.2l-5.4 5.4"/>',
  send: '<path d="M12 19V5.5M6.2 11.2 12 5.4l5.8 5.8"/>',
  stop: '<rect x="7" y="7" width="10" height="10" rx="2.4" fill="currentColor" stroke="none"/>',
  plus: '<path d="M12 5.5v13M5.5 12h13"/>',
  close: '<path d="m6.5 6.5 11 11M17.5 6.5l-11 11"/>',
  check: '<path d="m5.5 12.6 4.2 4.2 8.8-9.6"/>',
  down: '<path d="m6.5 9.5 5.5 5.5 5.5-5.5"/>',
  up: '<path d="m6.5 14.5 5.5-5.5 5.5 5.5"/>',
  right: '<path d="m9.5 6.5 5.5 5.5-5.5 5.5"/>',
  upDown: '<path d="m8.3 9.7 3.7-3.7 3.7 3.7M8.3 14.3l3.7 3.7 3.7-3.7"/>',
  left: '<path d="m14.5 6.5-5.5 5.5 5.5 5.5"/>',
  back: '<path d="M19 12H5.5M11 6.2 5.2 12l5.8 5.8"/>',
  search: '<circle cx="11" cy="11" r="5.8"/><path d="m15.4 15.4 4.1 4.1"/>',
  more: '<circle cx="6" cy="12" r="1.3" fill="currentColor"/><circle cx="12" cy="12" r="1.3" fill="currentColor"/><circle cx="18" cy="12" r="1.3" fill="currentColor"/>',
  attach: '<path d="m19.2 11.3-7 7a4.4 4.4 0 0 1-6.3-6.2l7.4-7.4a3 3 0 0 1 4.2 4.2l-7.3 7.3a1.5 1.5 0 0 1-2.1-2.1l6.5-6.5"/>',
  trash: '<path d="M4.5 7h15M9.5 7V5.2A1.2 1.2 0 0 1 10.7 4h2.6a1.2 1.2 0 0 1 1.2 1.2V7M6.5 7l.8 11.1A2 2 0 0 0 9.3 20h5.4a2 2 0 0 0 2-1.9L17.5 7M10.2 10.5v6M13.8 10.5v6"/>',
  download: '<path d="M12 4.5v10.5M6.7 10.2 12 15.5l5.3-5.3M5 19.5h14"/>',
  upload: '<path d="M12 15.5V5M6.7 9.8 12 4.5l5.3 5.3M5 19.5h14"/>',
  copy: '<rect x="8.5" y="8.5" width="11" height="11" rx="2.4"/><path d="M15.5 8.5V6.9a2.4 2.4 0 0 0-2.4-2.4H6.9a2.4 2.4 0 0 0-2.4 2.4v6.2a2.4 2.4 0 0 0 2.4 2.4h1.6"/>',
  share: '<path d="M12 14.5V4M8 7.5 12 3.5l4 4M7.5 10.5H6.7a2.2 2.2 0 0 0-2.2 2.2v5.6a2.2 2.2 0 0 0 2.2 2.2h10.6a2.2 2.2 0 0 0 2.2-2.2v-5.6a2.2 2.2 0 0 0-2.2-2.2h-.8"/>',
  pencil: '<path d="M14.5 5.8 18.2 9.5M5 19l.9-4 9.8-9.8a2 2 0 0 1 2.8 0l.3.3a2 2 0 0 1 0 2.8L9 18.1z"/>',
  refresh: '<path d="M19 12a7 7 0 0 1-12.3 4.6M5 12a7 7 0 0 1 12.3-4.6"/><path d="M17.8 4v3.8H14M6.2 20v-3.8H10"/>',
  pin: '<path d="M9.4 4h5.2M10.2 4v5.2L7 12.8v1.6h10v-1.6l-3.2-3.6V4M12 14.4V20"/>',
  archive: '<rect x="3.5" y="5" width="17" height="4.5" rx="1.6"/><path d="M5.2 9.5v7.3A2.2 2.2 0 0 0 7.4 19h9.2a2.2 2.2 0 0 0 2.2-2.2V9.5M10 13.2h4"/>',
  give: '<path d="M4.8 18.6v-2.4a5.4 5.4 0 0 1 5.4-5.4h8.6M13.8 5.6l5.2 5.2-5.2 5.2"/>',
  open: '<path d="M13.5 5H19v5.5M19 5l-8 8M10.5 6.5H7.2A2.2 2.2 0 0 0 5 8.7v8.1A2.2 2.2 0 0 0 7.2 19h8.1a2.2 2.2 0 0 0 2.2-2.2v-3.3"/>',
  order: '<path d="M7.5 5v14M4.2 15.6l3.3 3.4 3.3-3.4M16.5 19V5M13.2 8.4l3.3-3.4 3.3 3.4"/>',
  rows: '<path d="M9 7h10.5M9 12h10.5M9 17h10.5M4.6 7h.01M4.6 12h.01M4.6 17h.01"/>',
  tiles: '<rect x="4.5" y="4.5" width="6.2" height="6.2" rx="1.7"/><rect x="13.3" y="4.5" width="6.2" height="6.2" rx="1.7"/><rect x="4.5" y="13.3" width="6.2" height="6.2" rx="1.7"/><rect x="13.3" y="13.3" width="6.2" height="6.2" rx="1.7"/>',
  code: '<path d="m8.2 7.8-4.4 4.2 4.4 4.2M15.8 7.8l4.4 4.2-4.4 4.2M13.6 5.5l-3.2 13"/>',
  changes: '<path d="M12 4.5v9M7.5 9h9M7.5 19h9"/>',

  // Things
  folder: '<path d="M3.5 8.2A2.2 2.2 0 0 1 5.7 6h3.5l2 2.2h7.1a2.2 2.2 0 0 1 2.2 2.2v5.9a2.2 2.2 0 0 1-2.2 2.2H5.7a2.2 2.2 0 0 1-2.2-2.2z"/>',
  folderPlus: '<path d="M3.5 8.2A2.2 2.2 0 0 1 5.7 6h3.5l2 2.2h7.1a2.2 2.2 0 0 1 2.2 2.2v5.9a2.2 2.2 0 0 1-2.2 2.2H5.7a2.2 2.2 0 0 1-2.2-2.2z"/><path d="M12 11v5M9.5 13.5h5"/>',
  move: '<path d="M3.5 8.2A2.2 2.2 0 0 1 5.7 6h3.5l2 2.2h7.1a2.2 2.2 0 0 1 2.2 2.2v5.9a2.2 2.2 0 0 1-2.2 2.2H5.7a2.2 2.2 0 0 1-2.2-2.2z"/><path d="M8.8 13.5h6M12.4 11l2.5 2.5-2.5 2.5"/>',
  file: '<path d="M13.2 3.5H8a2.2 2.2 0 0 0-2.2 2.2v12.6A2.2 2.2 0 0 0 8 20.5h8a2.2 2.2 0 0 0 2.2-2.2V8.5z"/><path d="M13 3.8V7a1.6 1.6 0 0 0 1.6 1.6h3.3"/>',
  sound: '<path d="M4 10.4v3.2M8 7.4v9.2M12 4.5v15M16 8.4v7.2M20 10.8v2.4"/>',
  image: '<rect x="3.5" y="5" width="17" height="14" rx="2.6"/><circle cx="8.7" cy="10" r="1.6"/><path d="m4.5 17 4.6-4.3 3.3 3 2.8-2.5 4.3 3.9"/>',
  laptop: '<rect x="5" y="5.5" width="14" height="9.5" rx="1.8"/><path d="M2.8 18.5h18.4"/>',
  phone: '<rect x="7.2" y="3.5" width="9.6" height="17" rx="2.4"/><path d="M10.8 17.6h2.4"/>',
  key: '<circle cx="8.3" cy="15.7" r="3.8"/><path d="m11 13 8-8M16 8l2.5 2.5M13.7 10.3l1.8 1.8"/>',
  lock: '<rect x="5.5" y="10.5" width="13" height="9.5" rx="2.4"/><path d="M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5"/>',
  globe: '<circle cx="12" cy="12" r="8"/><path d="M4 12h16M12 4c2.3 2.2 3.4 4.9 3.4 8s-1.1 5.8-3.4 8c-2.3-2.2-3.4-4.9-3.4-8S9.7 6.2 12 4z"/>',
  window: '<rect x="3.5" y="5" width="17" height="14" rx="2.6"/><path d="M3.5 9.4h17"/>',
  terminal: '<rect x="3.5" y="5" width="17" height="14" rx="2.6"/><path d="m7.5 10 2.8 2.3-2.8 2.3M12.5 14.8h4"/>',
  clock: '<circle cx="12" cy="12" r="8"/><path d="M12 7.5V12l3 2"/>',
  calendar: '<rect x="4" y="5.5" width="16" height="14.5" rx="2.6"/><path d="M4 10.2h16M8.4 3.5v4M15.6 3.5v4"/>',
  bell: '<path d="M6.5 16.5V11a5.5 5.5 0 0 1 11 0v5.5l1.5 2h-14zM10.2 20.5a2 2 0 0 0 3.6 0"/>',
  eye: '<path d="M2.8 12S6 6 12 6s9.2 6 9.2 6-3.2 6-9.2 6-9.2-6-9.2-6z"/><circle cx="12" cy="12" r="2.6"/>',
  screen: '<rect x="3.5" y="4.5" width="17" height="11.5" rx="2.2"/><path d="M9 20h6M12 16v4"/>',
  agent: '<circle cx="12" cy="9" r="3.6"/><path d="M5.2 19.5a6.8 6.8 0 0 1 13.6 0"/>',
  memory: '<path d="M12 6.6C9.9 5.2 7.3 4.6 4 4.8v13c3.3-.2 5.9.4 8 1.8 2.1-1.4 4.7-2 8-1.8v-13c-3.3-.2-5.9.4-8 1.8z"/><path d="M12 6.6v13"/>',
  model: '<path d="M12 3.8 19 8v8l-7 4.2L5 16V8z"/><path d="M5.3 8.2 12 12l6.7-3.8M12 12v8"/>',
  plug: '<path d="M9 3.5v4M15 3.5v4M6.5 7.5h11V11a5.5 5.5 0 0 1-11 0zM12 16.5v4"/>',
  skill: '<path d="M2.8 9.6 12 5.2l9.2 4.4-9.2 4.4z"/><path d="M6.8 11.8v4c1.4 1.4 3.2 2.1 5.2 2.1s3.8-.7 5.2-2.1v-4M21.2 9.8v4.7"/>',

  // What something says about itself
  warning: '<path d="M12 4.5 20.5 19h-17z"/><path d="M12 10v4.2"/><circle cx="12" cy="16.6" r=".7" fill="currentColor"/>',
  info: '<circle cx="12" cy="12" r="8"/><path d="M12 11v5"/><circle cx="12" cy="8" r=".7" fill="currentColor"/>',
  sun: '<circle cx="12" cy="12" r="3.8"/><path d="M12 3.5v2M12 18.5v2M3.5 12h2M18.5 12h2M6 6l1.4 1.4M16.6 16.6 18 18M6 18l1.4-1.4M16.6 7.4 18 6"/>',
  moon: '<path d="M19.5 14.2A8 8 0 0 1 9.8 4.5a8 8 0 1 0 9.7 9.7z"/>',
  system: '<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z" fill="currentColor" stroke="none"/>',
  keys: '<rect x="3" y="6.5" width="18" height="11" rx="2.4"/><path d="M6.5 10h.01M10 10h.01M13.5 10h.01M17 10h.01M8 14h8"/>',
} as const;

export type Sign = keyof typeof signs;

export function drawing(sign: Sign): string {
  return signs[sign];
}

export const all = Object.keys(signs) as Sign[];
