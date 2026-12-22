-- Everything Starfen remembers. Until the first release, there are no migrations: a change goes
-- right into this file, and a database that exists already gets it by hand.

-- Conversations and their items, shaped by OpenAI's Conversations API. `seq` is the order rows were
-- added, and lists and paging follow it.
CREATE TABLE IF NOT EXISTS conversations (
    seq        INTEGER PRIMARY KEY AUTOINCREMENT,
    id         TEXT    NOT NULL UNIQUE,  -- conv_...
    created_at INTEGER NOT NULL,         -- Unix seconds
    metadata   TEXT    NOT NULL          -- JSON object of strings
);

CREATE TABLE IF NOT EXISTS items (
    seq             INTEGER PRIMARY KEY AUTOINCREMENT,
    id              TEXT NOT NULL UNIQUE,  -- msg_..., fc_..., ...
    conversation_id TEXT NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
    body            TEXT NOT NULL          -- the whole item as JSON, exactly as the API returns it
);

CREATE INDEX IF NOT EXISTS items_by_conversation ON items (conversation_id, seq);

-- What was said, so that it can be found: the words of some items, without the pictures, and
-- without all that was done in between.
CREATE TABLE IF NOT EXISTS texts (
    seq  INTEGER PRIMARY KEY REFERENCES items (seq) ON DELETE CASCADE,
    at   INTEGER NOT NULL,  -- Unix seconds
    role TEXT    NOT NULL,  -- user or assistant
    text TEXT    NOT NULL
);

-- Files that the user gave agents, shaped by OpenAI's Files API, in `files/<day>/`. People may
-- move or rename them there, so each one is also known by its device and inode.
CREATE TABLE IF NOT EXISTS files (
    seq        INTEGER PRIMARY KEY AUTOINCREMENT,
    id         TEXT    NOT NULL UNIQUE,  -- file-...
    path       TEXT    NOT NULL,         -- in the folder `files`, such as 2026-12-21/Prices.xlsx
    bytes      INTEGER NOT NULL,
    created_at INTEGER NOT NULL,         -- Unix seconds
    purpose    TEXT    NOT NULL,         -- such as user_data
    device     INTEGER NOT NULL,         -- with `inode`, what the file is
    inode      INTEGER NOT NULL
);

-- Who may use this server. A key is shown once, when it's made. Here is only its hash, so a copy of
-- this file opens nothing.
CREATE TABLE IF NOT EXISTS keys (
    seq        INTEGER PRIMARY KEY AUTOINCREMENT,
    id         TEXT    NOT NULL UNIQUE,  -- key_...
    hash       BLOB    NOT NULL,         -- SHA-256 of the secret half of the key
    name       TEXT    NOT NULL,         -- what the device calls itself, so only for showing
    platform   TEXT    NOT NULL,         -- such as iOS; `script` for a key that the owner made
    thumbprint TEXT,                     -- of the key pair that the device keeps (RFC 7638). Without one, the key alone is enough
    address    TEXT,                     -- where the device reaches this server, such as https://mac.example.ts.net
    source     TEXT,                     -- the network address it paired from, if a proxy told
    added_by   TEXT,                     -- the key that allowed it. Without one, the owner did, on this computer
    created_at INTEGER NOT NULL,         -- Unix seconds
    used_at    INTEGER NOT NULL,
    scopes     TEXT    NOT NULL          -- what it may do, as a JSON list such as ["shared:write"]
);

-- What this server is called by, whatever its address is.
CREATE TABLE IF NOT EXISTS server (
    id TEXT NOT NULL                     -- srv_...
);
