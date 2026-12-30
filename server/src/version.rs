//! Which Starfen this is, by name. A release is its three numbers. A build between two releases
//! says what it leads to, and how far it is. The README has examples.

use std::sync::LazyLock;

static NAME: LazyLock<String> = LazyLock::new(|| {
    let file = env!("CARGO_PKG_VERSION");
    if let Some(named) = option_env!("STARFEN_VERSION") {
        return named.into();
    }
    let commits = option_env!("STARFEN_COMMITS").and_then(|commits| commits.parse().ok());
    match (commits, option_env!("STARFEN_COMMIT")) {
        (Some(commits), Some(commit)) => name(
            file,
            option_env!("STARFEN_RELEASED"),
            commits,
            commit,
            option_env!("STARFEN_BUILT"),
        ),
        // Built away from its repository: only the numbers are known.
        _ => file.into(),
    }
});

/// The name of this build, as `build.rs` found it out.
pub fn version() -> &'static str {
    &NAME
}

/// `file` is what the project says it is, `released` the name of the last release, `commits` how
/// many came after that, and `built` when it was made, if something wasn't committed.
fn name(
    file: &str,
    released: Option<&str>,
    commits: u32,
    commit: &str,
    built: Option<&str>,
) -> String {
    // At a release with nothing changed, it is that release.
    if let (Some(released), 0, None) = (released, commits, built) {
        return released.into();
    }
    // What comes after a release leads to the next one. A candidate leads to its own number.
    let after = released.map(|last| match last.split_once('-') {
        Some((numbers, _)) => numbers.to_owned(),
        None => next(last),
    });
    let leads_to = after
        .filter(|after| numbers(after) > numbers(file))
        .unwrap_or_else(|| file.to_owned());
    let built = built.map(|at| format!(".{at}")).unwrap_or_default();
    format!("{leads_to}-dev.{commits}+g{commit}{built}")
}

fn numbers(version: &str) -> Vec<u64> {
    let parts = version.split('.');
    parts.map(|part| part.parse().unwrap_or(0)).collect()
}

/// One patch more: after 0.2.0 comes 0.2.1.
fn next(version: &str) -> String {
    let mut numbers = numbers(version);
    if let Some(patch) = numbers.last_mut() {
        *patch += 1;
    }
    let parts: Vec<String> = numbers.iter().map(u64::to_string).collect();
    parts.join(".")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_release_is_its_numbers_and_nothing_else() {
        assert_eq!(name("0.2.0", Some("0.2.0"), 0, "3f9a1c2", None), "0.2.0");
        assert_eq!(
            name("0.2.0", Some("0.2.0-rc.1"), 0, "3f9a1c2", None),
            "0.2.0-rc.1"
        );
    }

    #[test]
    fn a_build_in_between_says_what_it_leads_to_and_how_far_it_is() {
        // Before the first release, every commit counts.
        assert_eq!(
            name("0.1.0", None, 7, "3f9a1c2", None),
            "0.1.0-dev.7+g3f9a1c2"
        );
        // After a release it leads to the next patch, until the file says more.
        assert_eq!(
            name("0.2.0", Some("0.2.0"), 17, "3f9a1c2", None),
            "0.2.1-dev.17+g3f9a1c2"
        );
        assert_eq!(
            name("0.3.0", Some("0.2.0"), 17, "3f9a1c2", None),
            "0.3.0-dev.17+g3f9a1c2"
        );
        assert_eq!(
            name("0.2.0", Some("0.2.9"), 2, "3f9a1c2", None),
            "0.2.10-dev.2+g3f9a1c2"
        );
        // After a candidate it still leads to that candidate's release.
        assert_eq!(
            name("0.2.0", Some("0.2.0-rc.1"), 2, "3f9a1c2", None),
            "0.2.0-dev.2+g3f9a1c2"
        );
    }

    #[test]
    fn what_is_not_committed_is_told_by_the_time_of_the_build() {
        assert_eq!(
            name("0.1.0", None, 7, "3f9a1c2", Some("20261230T1340")),
            "0.1.0-dev.7+g3f9a1c2.20261230T1340"
        );
        assert_eq!(
            name("0.2.0", Some("0.2.0"), 0, "3f9a1c2", Some("20261230T1340")),
            "0.2.1-dev.0+g3f9a1c2.20261230T1340"
        );
    }
}
