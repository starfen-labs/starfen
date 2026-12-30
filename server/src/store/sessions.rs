//! Which sessions agents had for conversations. They keep those themselves, also when the user deletes
//! a conversation here. So this remembers which ones the user doesn't want to see again.

use std::collections::HashMap;

use anyhow::Result;
use rusqlite::{Transaction, params};

use super::{Store, change};
use crate::objects::{Conversation, now};

impl Store {
    /// The sessions of an agent that were deleted with their conversations, and when. One that's still
    /// in another conversation isn't among them.
    pub fn deleted_sessions(&self, agent: &str) -> Result<HashMap<String, i64>> {
        let sql = "SELECT id, max(deleted_at) FROM sessions
             WHERE agent = ?1 AND deleted_at IS NOT NULL AND id NOT IN (
                 SELECT metadata ->> '$.session' FROM conversations
                 WHERE metadata ->> '$.agent' = ?1 AND metadata ->> '$.session' IS NOT NULL
             ) GROUP BY id";
        self.read(|db| {
            let mut query = db.prepare_cached(sql)?;
            let found = query.query_map([agent], |row| Ok((row.get(0)?, row.get(1)?)))?;
            Ok(found.collect::<rusqlite::Result<_>>()?)
        })
    }
}

/// Note which session a conversation has. Whatever another one was given in it was also given to this
/// one. A session that's only to be copied stays the other one's.
pub(super) fn note(tx: &Transaction, conversation: &Conversation) -> Result<()> {
    let about = |key| conversation.metadata.get(key);
    let (Some(agent), Some(session)) = (about("agent"), about("session")) else {
        return Ok(());
    };
    let files = "INSERT OR IGNORE INTO attached (file_id, conversation_id)
         SELECT file_id, ?3 FROM sessions JOIN attached USING (conversation_id)
         WHERE agent = ?1 AND id = ?2";
    change(tx, files, [agent, session, &conversation.id])?;
    if about("fork").is_none() {
        let sql = "INSERT OR IGNORE INTO sessions (agent, id, conversation_id) VALUES (?1, ?2, ?3)";
        change(tx, sql, [agent, session, &conversation.id])?;
    }
    Ok(())
}

/// The conversation is about to be deleted, and all the sessions that it had with it.
pub(super) fn delete(tx: &Transaction, conversation: &Conversation) -> Result<()> {
    note(tx, conversation)?;
    let sql = "UPDATE sessions SET deleted_at = ?2 WHERE conversation_id = ?1";
    change(tx, sql, params![conversation.id, now()])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;
    use tempfile::TempDir;

    use super::*;
    use crate::{objects::Metadata, store::Upload};

    const AGENT: &str = "some-agent";

    fn store() -> (TempDir, Store) {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("starfen.db")).unwrap();
        (dir, store)
    }

    fn set(metadata: &mut Metadata, session: Option<&str>, is_copy: bool) {
        metadata.set("agent", Some(AGENT));
        metadata.set("session", session);
        metadata.set("fork", is_copy.then_some("true"));
    }

    /// A new conversation that goes on with a session, or with a copy of it.
    fn begin(store: &Store, session: &str, is_copy: bool) -> String {
        let mut new = Conversation::new(Metadata::default());
        set(&mut new.metadata, Some(session), is_copy);
        store.add_conversation(&new, &[]).unwrap();
        new.id
    }

    fn go_on(store: &Store, conversation: &str, session: Option<&str>, is_copy: bool) {
        let edit = |metadata: &mut Metadata| set(metadata, session, is_copy);
        store.change_metadata(conversation, edit).unwrap().unwrap();
    }

    /// The user gives a conversation a file.
    fn give(store: &Store, conversation: &str, file: &str) {
        let upload = Upload {
            id: file.into(),
            path: scenario()["files.sheet"].into(),
            bytes: 1,
            created_at: 0,
            purpose: "user_data".into(),
            device: 0,
            inode: 0,
        };
        if store.upload(file).unwrap().is_none() {
            store.add_upload(&upload).unwrap();
        }
        store.attach(conversation, file).unwrap();
    }

    /// Delete a conversation. Returns the files that go with it.
    fn delete(store: &Store, conversation: &str) -> Vec<String> {
        let mut files = store.delete_conversation(conversation).unwrap().unwrap();
        files.sort();
        files
    }

    fn deleted(store: &Store) -> Vec<String> {
        let mut found: Vec<_> = store.deleted_sessions(AGENT).unwrap().into_keys().collect();
        found.sort();
        found
    }

    #[test]
    fn a_conversation_takes_every_session_along_that_it_had() {
        let (_dir, store) = store();
        let one = begin(&store, "s1", false);
        // The user goes back in it, so it goes on in a copy. Then they begin afresh.
        go_on(&store, &one, Some("s1"), true);
        go_on(&store, &one, Some("s2"), false);
        go_on(&store, &one, None, false);
        go_on(&store, &one, Some("s3"), false);
        assert!(deleted(&store).is_empty());
        delete(&store, &one);
        assert_eq!(deleted(&store), ["s1", "s2", "s3"]);
        assert!(store.deleted_sessions("other-agent").unwrap().is_empty());
        assert!(store.delete_conversation(&one).unwrap().is_none());
    }

    #[test]
    fn a_session_is_there_as_long_as_someone_has_it() {
        let (_dir, store) = store();
        let [one, other] = [(); 2].map(|()| begin(&store, "s1", false));
        delete(&store, &one);
        assert!(deleted(&store).is_empty());
        delete(&store, &other);
        assert_eq!(deleted(&store), ["s1"]);
        // Someone goes on with it after all.
        let again = begin(&store, "s1", false);
        assert!(deleted(&store).is_empty());
        delete(&store, &again);
        assert_eq!(deleted(&store), ["s1"]);

        // What was only to be copied is still whose it was.
        let copy = begin(&store, "s2", true);
        delete(&store, &copy);
        assert_eq!(deleted(&store), ["s1"]);
    }

    #[test]
    fn a_file_goes_with_the_last_one_who_was_given_it() {
        let (_dir, store) = store();
        let one = begin(&store, "s1", false);
        give(&store, &one, "file-1");
        let copy = begin(&store, "s1", true);
        give(&store, &one, "file-2");
        // Only now does the agent make the copy, so all of that is in there.
        go_on(&store, &copy, Some("s2"), false);
        give(&store, &one, "file-3");
        assert_eq!(delete(&store, &one), ["file-3"]);

        // The copy goes back too, and someone goes on with the session that it had before.
        go_on(&store, &copy, Some("s2"), true);
        go_on(&store, &copy, Some("s3"), false);
        let later = begin(&store, "s2", false);
        assert!(delete(&store, &copy).is_empty());
        assert_eq!(delete(&store, &later), ["file-1", "file-2"]);

        // Two are in the same session, so both show what one of them was given.
        let [one, other] = [(); 2].map(|()| begin(&store, "s4", false));
        give(&store, &one, "file-4");
        assert!(delete(&store, &one).is_empty());
        assert_eq!(delete(&store, &other), ["file-4"]);
    }

    #[test]
    fn nobody_knows_who_has_a_file_from_before() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("starfen.db");
        let store = Store::open(&path).unwrap();
        let one = begin(&store, "s1", false);
        give(&store, &one, "file-1");
        let before = "DROP TABLE sessions; DROP TABLE attached;";
        store.db().execute_batch(before).unwrap();
        drop(store);

        let store = Store::open(&path).unwrap();
        give(&store, &one, "file-1");
        give(&store, &one, "file-2");
        go_on(&store, &one, Some("s2"), false);
        assert_eq!(delete(&store, &one), ["file-2"]);
        assert_eq!(deleted(&store), ["s1", "s2"]);
    }
}
