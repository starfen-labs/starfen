// What a file is called at the end of a path, and the folder that it is in.
// Of Swift's FileKeeper.swift only this is here: the rest reads disks and servers.

export const FilePath = {
  name(path: string): string {
    return path.split("/").filter((part) => part !== "").at(-1) ?? "";
  },
};
