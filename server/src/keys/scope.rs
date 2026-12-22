//! What a key may do: scopes such as `agents:read` or `shared/photos:write`, where `*` is every
//! area. What no scope names isn't allowed. A space in a folder's name is written `%20`.

use std::{
    fmt,
    path::{Path, PathBuf},
};

use percent_encoding::percent_decode_str;

use crate::objects::Invalid;

/// How many scopes a key can have, and how long one can be.
const MOST: usize = 32;
const LONGEST: usize = 512;

/// What there is to use.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Area {
    /// The agents, and the conversations with them.
    Agents,
    /// The computers of agents.
    Computers,
    /// The files that the user gave agents.
    Uploads,
    /// The folder that the user shares, at `/shared`.
    Shared,
    /// All files of the server's own computer, at `/host`.
    Host,
    /// Models and where they come from, connections, and what the user decided about this
    /// computer.
    Settings,
    /// Keys, and pairing.
    Keys,
}

const AREAS: [(Area, &str); 7] = [
    (Area::Agents, "agents"),
    (Area::Computers, "computers"),
    (Area::Uploads, "uploads"),
    (Area::Shared, "shared"),
    (Area::Host, "host"),
    (Area::Settings, "settings"),
    (Area::Keys, "keys"),
];

impl Area {
    pub fn name(self) -> &'static str {
        let mut all = AREAS.iter();
        let found = all.find(|(area, _)| *area == self);
        found.map(|(_, name)| *name).unwrap_or_default()
    }

    /// Whether a scope can name a folder in it.
    fn has_folders(self) -> bool {
        matches!(self, Self::Shared | Self::Host)
    }
}

/// How far a key goes in an area: look, use, or also decide about it. Each level has those
/// before it.
#[derive(Clone, Copy, Debug, PartialEq, PartialOrd)]
pub enum Level {
    Read,
    Write,
    Manage,
}

const LEVELS: [(Level, &str); 3] = [
    (Level::Read, "read"),
    (Level::Write, "write"),
    (Level::Manage, "manage"),
];

impl Level {
    pub fn name(self) -> &'static str {
        let mut all = LEVELS.iter();
        let found = all.find(|(level, _)| *level == self);
        found.map(|(_, name)| *name).unwrap_or_default()
    }
}

#[derive(Clone, Debug, PartialEq)]
struct Scope {
    /// `None` is every area.
    area: Option<Area>,
    /// From where the area starts. `None` is all of it.
    folder: Option<PathBuf>,
    level: Level,
}

impl Scope {
    const ALL: Self = Self {
        area: None,
        folder: None,
        level: Level::Manage,
    };

    fn read(written: &str) -> Result<Self, Invalid> {
        let invalid =
            |why: &str| Invalid::new("scopes", format!("'{written}' isn't a scope. {why}"));
        if written == "*" {
            return Ok(Self::ALL);
        }
        if written.len() > LONGEST {
            return Err(Invalid::new("scopes", "This scope is too long."));
        }
        // A folder's name can have a colon in it, so the last one counts.
        let Some((what, level)) = written.rsplit_once(':') else {
            let why = "It ends with how far it goes: ':read', ':write' or ':manage'.";
            return Err(invalid(why));
        };
        let mut levels = LEVELS.iter();
        let Some((level, _)) = levels.find(|(_, name)| *name == level) else {
            return Err(invalid("It ends with ':read', ':write' or ':manage'."));
        };
        let (area, folder) = match what.split_once('/') {
            Some((area, folder)) => (area, Some(folder)),
            None => (what, None),
        };
        let area = match area {
            "*" => None,
            name => {
                let mut areas = AREAS.iter();
                let Some((area, _)) = areas.find(|(_, known)| *known == name) else {
                    let known: Vec<_> = AREAS.iter().map(|(_, name)| *name).collect();
                    let why = format!("It begins with one of {}, or '*'.", known.join(", "));
                    return Err(invalid(&why));
                };
                Some(*area)
            }
        };
        let folder = match folder {
            None => None,
            Some(_) if !area.is_some_and(Area::has_folders) => {
                let why = "Only 'shared' and 'host' take a folder for now. A scope for one agent \
                           or one computer comes later.";
                return Err(invalid(why));
            }
            Some(folder) => {
                let Ok(folder) = percent_decode_str(folder).decode_utf8() else {
                    return Err(invalid("The name of its folder can't be read."));
                };
                let is_hidden = folder.chars().any(char::is_control);
                let mut parts = folder.split('/').filter(|part| !part.is_empty());
                if is_hidden || parts.clone().any(|part| [".", ".."].contains(&part)) {
                    return Err(invalid("Its folder is a plain path, without '..'."));
                }
                let path: PathBuf = parts.by_ref().collect();
                (!path.as_os_str().is_empty()).then_some(path)
            }
        };
        let scope = Self {
            area,
            folder,
            level: *level,
        };
        // Every area as far as it goes is everything.
        Ok(if scope.is_all() { Self::ALL } else { scope })
    }

    fn is_all(&self) -> bool {
        self.area.is_none() && self.level == Level::Manage
    }

    /// Whether this one allows all that the other one does.
    fn covers(&self, other: &Self) -> bool {
        let is_area = self.area.is_none() || self.area == other.area;
        let is_folder = match (&self.folder, &other.folder) {
            (None, _) => true,
            (Some(mine), Some(theirs)) => theirs.starts_with(mine),
            (Some(_), None) => false,
        };
        is_area && is_folder && self.level >= other.level
    }
}

impl fmt::Display for Scope {
    fn fmt(&self, text: &mut fmt::Formatter) -> fmt::Result {
        if self.is_all() {
            return text.write_str("*");
        }
        text.write_str(self.area.map_or("*", Area::name))?;
        if let Some(folder) = &self.folder {
            let folder = folder.to_string_lossy();
            write!(text, "/{}", folder.replace('%', "%25").replace(' ', "%20"))?;
        }
        write!(text, ":{}", self.level.name())
    }
}

/// All that a key may do.
#[derive(Clone, Debug, PartialEq)]
pub struct Scopes(Vec<Scope>);

impl Scopes {
    /// Everything: what the owner may do, and a key that came with no limits.
    pub fn all() -> Self {
        Self(vec![Scope::ALL])
    }

    /// What someone asks a new key to have. Each entry is a scope, or several with spaces between
    /// them. A single one that's wrong makes all of it wrong.
    pub fn parse<Text: AsRef<str>>(written: &[Text]) -> Result<Self, Invalid> {
        let mut scopes = Vec::new();
        let all = written
            .iter()
            .flat_map(|one| one.as_ref().split_whitespace());
        for one in all {
            let scope = Scope::read(one)?;
            if scopes.contains(&scope) {
                continue;
            }
            // Before the next one is compared with all of these: a long list costs no time.
            if scopes.len() == MOST {
                let message = format!("A key has at most {MOST} scopes.");
                return Err(Invalid::new("scopes", message));
            }
            scopes.push(scope);
        }
        if scopes.is_empty() {
            let message = "A key needs at least one scope, such as 'shared:read'. '*' is \
                           everything.";
            return Err(Invalid::new("scopes", message));
        }
        // With everything, the rest says nothing more.
        if scopes.iter().any(Scope::is_all) {
            return Ok(Self::all());
        }
        Ok(Self(scopes))
    }

    /// What's kept with a key. A scope that this version can't read allows nothing.
    pub fn stored(written: &[String]) -> Self {
        let scopes = written.iter().filter_map(|one| Scope::read(one).ok());
        Self(scopes.collect())
    }

    /// The way they're written, each by itself.
    pub fn written(&self) -> Vec<String> {
        self.0.iter().map(ToString::to_string).collect()
    }

    pub fn is_all(&self) -> bool {
        self.0.iter().any(Scope::is_all)
    }

    /// Whether the key may do this in all of an area.
    pub fn allow(&self, area: Area, level: Level) -> bool {
        self.within(area, level).any(|folder| folder.is_none())
    }

    /// Whether the key may do this in an area, or in some folder there.
    pub fn touch(&self, area: Area, level: Level) -> bool {
        self.within(area, level).next().is_some()
    }

    /// Where in an area the key may do this: each folder, from where the area starts. `None` is
    /// all of the area.
    pub fn within(&self, area: Area, level: Level) -> impl Iterator<Item = Option<&Path>> {
        let reach =
            move |scope: &&Scope| scope.area.is_none_or(|one| one == area) && scope.level >= level;
        self.0
            .iter()
            .filter(reach)
            .map(|scope| scope.folder.as_deref())
    }

    /// Whether these allow all that the others do. A key hands on what it has, and no more.
    pub fn cover(&self, others: &Self) -> bool {
        let is_covered = |other: &Scope| self.0.iter().any(|mine| mine.covers(other));
        others.0.iter().all(is_covered)
    }
}

impl fmt::Display for Scopes {
    fn fmt(&self, text: &mut fmt::Formatter) -> fmt::Result {
        text.write_str(&self.written().join(" "))
    }
}

/// Someone asked a key to hand on more than it has. These are the scopes that were asked for.
#[derive(Debug)]
pub struct Beyond(pub Scopes);

impl fmt::Display for Beyond {
    fn fmt(&self, text: &mut fmt::Formatter) -> fmt::Result {
        let scopes = &self.0;
        write!(
            text,
            "Nobody lets a device do more than they may themselves, and this would be '{scopes}'."
        )
    }
}

impl std::error::Error for Beyond {}

/// How a scope is written for an area and a level, to tell someone what's missing.
pub fn written(area: Area, level: Level) -> String {
    format!("{}:{}", area.name(), level.name())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scopes(written: &str) -> Scopes {
        Scopes::parse(&[written]).unwrap()
    }

    fn why(written: &[&str]) -> String {
        Scopes::parse(written).unwrap_err().message
    }

    #[test]
    fn scopes_are_read_and_written_the_same_way() {
        for written in [
            "*",
            "*:write",
            "*:read",
            "agents:read",
            "shared:write uploads:write",
            "shared/photos:read",
            "shared/My%20Photos/2026:write",
            "shared/Résumés:read",
            "host/Users/me/Desktop:read keys:manage",
            "shared/a:b:read",
            "shared/100%25:read",
        ] {
            assert_eq!(scopes(written).to_string(), written);
        }
        // Each entry of a list is one, or several.
        let list = Scopes::parse(&["shared:write", "uploads:write agents:read"]).unwrap();
        assert_eq!(
            list.written(),
            ["shared:write", "uploads:write", "agents:read"]
        );
        // What means the same is written one way.
        for (written, tidy) in [
            ("*:manage", "*"),
            ("shared:read * agents:write", "*"),
            ("shared:read shared:read", "shared:read"),
            ("shared/photos/:read", "shared/photos:read"),
            ("shared//photos:read", "shared/photos:read"),
            ("shared/:write", "shared:write"),
            ("  shared:read\n", "shared:read"),
        ] {
            assert_eq!(scopes(written).to_string(), tidy, "{written}");
        }
        assert_eq!(Scopes::all().written(), ["*"]);
    }

    #[test]
    fn what_is_not_a_scope_is_refused_when_a_key_is_made() {
        for (written, reason) in [
            ("", "at least one scope"),
            ("   ", "at least one scope"),
            ("shared", "ends with how far"),
            ("shared:", "':read', ':write' or ':manage'"),
            ("shared:all", "':read', ':write' or ':manage'"),
            ("Shared:read", "begins with one of"),
            ("files:read", "begins with one of"),
            (":read", "begins with one of"),
            ("**:read", "begins with one of"),
            ("shared/../etc:read", "without '..'"),
            ("shared/a/./b:read", "without '..'"),
            ("shared/a%2F..%2Fb:read", "without '..'"),
            ("shared/a%0Ab:read", "without '..'"),
            ("shared/%FF:read", "can't be read"),
            ("agents/personal:write", "comes later"),
            ("computers/one:read", "comes later"),
            ("*/photos:read", "comes later"),
            ("shared:read made-up", "isn't a scope"),
        ] {
            let why = why(&[written]);
            assert!(why.contains(reason), "{written}: {why}");
        }
        let long = format!("shared/{}:read", "a".repeat(600));
        assert!(why(&[&long]).contains("too long"));
        let many: Vec<_> = (0..40).map(|one| format!("shared/{one}:read")).collect();
        assert!(
            Scopes::parse(&many)
                .unwrap_err()
                .message
                .contains("at most")
        );
        // A list that's far too long is turned down before it costs anything.
        let far: Vec<_> = (0..300_000)
            .map(|one| format!("shared/{one}:read"))
            .collect();
        let began = std::time::Instant::now();
        assert!(Scopes::parse(&[far.join(" ")]).is_err());
        assert!(began.elapsed().as_secs() < 2);
        // The same one many times over is still one.
        let same = vec!["shared:read"; 1000];
        assert_eq!(Scopes::parse(&same).unwrap().written(), ["shared:read"]);
    }

    #[test]
    fn a_level_has_those_before_it_and_what_is_not_named_is_not_allowed() {
        let files = scopes("shared:write uploads:read");
        assert!(files.allow(Area::Shared, Level::Read));
        assert!(files.allow(Area::Shared, Level::Write));
        assert!(!files.allow(Area::Shared, Level::Manage));
        assert!(files.allow(Area::Uploads, Level::Read));
        assert!(!files.allow(Area::Uploads, Level::Write));
        for area in [
            Area::Agents,
            Area::Computers,
            Area::Host,
            Area::Settings,
            Area::Keys,
        ] {
            assert!(!files.touch(area, Level::Read), "{area:?}");
        }

        let no_managing = scopes("*:write");
        for (area, _) in AREAS {
            assert!(no_managing.allow(area, Level::Write), "{area:?}");
            assert!(!no_managing.allow(area, Level::Manage), "{area:?}");
        }
        assert!(!no_managing.is_all());
        for (area, _) in AREAS {
            assert!(Scopes::all().allow(area, Level::Manage), "{area:?}");
        }

        // A folder isn't all of its area.
        let photos = scopes("shared/photos:read");
        assert!(!photos.allow(Area::Shared, Level::Read));
        assert!(photos.touch(Area::Shared, Level::Read));
        assert!(!photos.touch(Area::Shared, Level::Write));
        assert!(!photos.touch(Area::Host, Level::Read));
        let folders: Vec<_> = photos.within(Area::Shared, Level::Read).collect();
        assert_eq!(folders, [Some(Path::new("photos"))]);
        let both = scopes("shared/photos:read shared:write");
        let folders: Vec<_> = both.within(Area::Shared, Level::Write).collect();
        assert_eq!(folders, [None]);

        // What a newer version wrote allows nothing here.
        let stored = Scopes::stored(&["made-up:read".into(), "shared:read".into()]);
        assert_eq!(stored.written(), ["shared:read"]);
        assert!(!Scopes::stored(&["made-up".into()]).touch(Area::Shared, Level::Read));
    }

    #[test]
    fn a_key_hands_on_what_it_has_and_no_more() {
        for (mine, theirs, covers) in [
            ("*", "*", true),
            ("*", "shared/photos:write keys:manage", true),
            ("*:write", "*", false),
            ("*:write", "*:write", true),
            ("*:write", "agents:write shared/photos:read", true),
            ("*:write", "keys:manage", false),
            ("shared:write", "shared:read", true),
            ("shared:read", "shared:write", false),
            ("shared:write", "*:read", false),
            (
                "shared:write uploads:write",
                "uploads:read shared/photos:write",
                true,
            ),
            ("shared/photos:write", "shared/photos/2026:read", true),
            ("shared/photos:write", "shared/photos:write", true),
            ("shared/photos:write", "shared:read", false),
            ("shared/photos:write", "shared/photo:read", false),
            ("shared/photos:write", "shared/photos2:read", false),
            ("shared/photos:read", "host/photos:read", false),
            ("shared/photos:read", "shared/Photos:read", false),
        ] {
            assert_eq!(
                scopes(mine).cover(&scopes(theirs)),
                covers,
                "{mine} / {theirs}"
            );
        }
    }
}
