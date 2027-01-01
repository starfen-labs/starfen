// What the model needs of Swift's Client.swift, which otherwise talks to a server: how WebDAV lists
// a file, and how an ID tells a session outside of Starfen.

export const StarfenClient = {
  isSession(id: string): boolean {
    return id.startsWith("sess_");
  },
};
