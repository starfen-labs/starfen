// What a device with a key may do, and the code that lets a new one ask to come in.
// Of Swift's Island.swift only this is here: the rest decides what the Mac's island shows.


export type DeviceScope = "everything" | "cantManage" | "filesOnly";

const scopeWords: Record<DeviceScope, { title: string; about: string; would: string }> = {
  everything: { title: "Everything", about: "All that you can do here", would: "It will do all that you can do here, also let other devices in." },
  cantManage: {
    title: "Can’t manage", about: "Agents and files, no settings",
    would: "It will talk to agents and handle files, and can’t change settings or keys.",
  },
  filesOnly: { title: "Files only", about: "The shared files, nothing else", would: "It will handle the shared files, and nothing else." },
};

export const DeviceScope = {
  all: ["everything", "cantManage", "filesOnly"] as readonly DeviceScope[],
  title: (scope: DeviceScope): string => scopeWords[scope].title,
  /** What it means in a few words, for the one who chooses among them. */
  about: (scope: DeviceScope): string => scopeWords[scope].about,
  /** What it means, said to the one who allows it. */
  would: (scope: DeviceScope): string => scopeWords[scope].would,
};

