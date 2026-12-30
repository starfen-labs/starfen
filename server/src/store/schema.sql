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

-- Those items that are long. What programs wrote is most of all that's here, and packed it takes a
-- quarter of the room. In `items`, such a one only has what queries look for.
CREATE TABLE IF NOT EXISTS packed (
    seq  INTEGER PRIMARY KEY REFERENCES items (seq) ON DELETE CASCADE,
    body BLOB NOT NULL                     -- the whole item as JSON, deflated
);

CREATE INDEX IF NOT EXISTS items_by_conversation ON items (conversation_id, seq);

-- What refers to a call: the call itself and its output by its `call_id`, and what an agent heard of
-- it later by its ID.
CREATE INDEX IF NOT EXISTS items_by_call
    ON items (coalesce(body ->> '$.result.id', body ->> '$.call_id'))
    WHERE coalesce(body ->> '$.result.id', body ->> '$.call_id') IS NOT NULL;

-- What the user decided when an agent asked. An agent only remembers what came of the call, so this is
-- kept here, for every agent, without what the call says too.
CREATE TABLE IF NOT EXISTS decisions (
    conversation_id TEXT    NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
    call            TEXT    NOT NULL,  -- the ID of what it asked for
    id              TEXT    NOT NULL,  -- of the request
    asked           TEXT    NOT NULL,  -- JSON: what the request said besides
    answer          TEXT    NOT NULL,  -- JSON
    at              INTEGER NOT NULL,  -- Unix seconds
    PRIMARY KEY (conversation_id, call, id)
) WITHOUT ROWID;

-- The sessions that agents had for conversations. This stays when those go, so that the past
-- sessions of a folder don't bring back what the user deleted.
CREATE TABLE IF NOT EXISTS sessions (
    agent           TEXT    NOT NULL,
    id              TEXT    NOT NULL,  -- the agent chose it
    conversation_id TEXT    NOT NULL,
    deleted_at      INTEGER,           -- when its conversation was, in Unix seconds
    PRIMARY KEY (agent, id, conversation_id)
) WITHOUT ROWID;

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

-- Which conversations were given a file. Each file also has a row without one, from the start. If it
-- lacks that, it's older than this table, and nobody knows who else was given it.
CREATE TABLE IF NOT EXISTS attached (
    file_id         TEXT NOT NULL REFERENCES files (id) ON DELETE CASCADE,
    conversation_id TEXT REFERENCES conversations (id) ON DELETE CASCADE,
    UNIQUE (file_id, conversation_id)
);

CREATE INDEX IF NOT EXISTS attached_by_conversation ON attached (conversation_id);

-- What clients remember here, so that the user's other devices have it too. Only they know what it
-- means, so a new kind of it needs no change here.
CREATE TABLE IF NOT EXISTS states (
    seq        INTEGER PRIMARY KEY AUTOINCREMENT,
    id         TEXT    NOT NULL UNIQUE,  -- a client chose it, such as personal.look
    value      TEXT    NOT NULL,         -- any JSON
    version    INTEGER NOT NULL,         -- goes up with each change
    updated_at INTEGER NOT NULL          -- Unix seconds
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
