//! Files over WebDAV (RFC 4918): `/shared/` is the folder the user shares, `/host/` this computer.
//! Pages load what they show through `/links/{key}/{path}`, with a key that may only look.

use std::{
    ffi::OsString,
    fmt::Write,
    fs::{self, Metadata},
    io::{self, ErrorKind},
    os::unix::{
        ffi::{OsStrExt, OsStringExt},
        fs::MetadataExt,
    },
    path::{Path, PathBuf},
    sync::Arc,
    time::UNIX_EPOCH,
};

use axum::{
    Extension, Json,
    body::Body,
    extract::{Request, State},
    http::{
        HeaderMap, HeaderName, HeaderValue, StatusCode, Uri,
        header::{
            ACCEPT, CACHE_CONTROL, CONTENT_SECURITY_POLICY, CONTENT_TYPE, ETAG, HOST, IF_MATCH,
            IF_NONE_MATCH, REFERRER_POLICY, X_CONTENT_TYPE_OPTIONS,
        },
    },
    response::{IntoResponse, Redirect, Response},
};
use futures_util::StreamExt;
use percent_encoding::{AsciiSet, NON_ALPHANUMERIC, percent_decode_str, percent_encode};
use rustix::io::Errno;
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{
    fs::File,
    io::{AsyncWriteExt, BufWriter},
    task::spawn_blocking,
};
use tower_http::services::ServeFile;

use super::{
    Result,
    auth::{self, Caller},
    error::Error,
    extract,
    gate::Via,
};
use crate::{
    keys::{
        Keys, Scopes,
        scope::{self, Level},
    },
    objects::Invalid,
    random::random_hex,
    working::{Area, Opened, Places, Working},
};

/// Where all links start.
pub const LINKS: &str = "/links/";

/// Where the web client shows a file, before the file's own address.
const PAGE: &str = "/files";

/// Characters that mean nothing special in an address.
const PLAIN: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'/')
    .remove(b'.')
    .remove(b'-')
    .remove(b'_')
    .remove(b'~');

/// An agent wrote these pages, or found them somewhere. As in T3 Code, they may run scripts, but
/// not as a part of the app.
const SANDBOX: &str = "sandbox allow-scripts allow-forms allow-popups \
                       allow-popups-to-escape-sandbox allow-downloads";

/// What a browser loads to show a page. Each only takes what it's made for, so a page can't read
/// any file it likes this way, as it could with `fetch` or as a JSON module.
const SHOWN: [&str; 17] = [
    "document",
    "iframe",
    "frame",
    "embed",
    "object",
    "image",
    "style",
    "script",
    "font",
    "audio",
    "video",
    "track",
    "worker",
    "sharedworker",
    "audioworklet",
    "paintworklet",
    "manifest",
];

const LOOKING: &str = "GET, HEAD, OPTIONS, PROPFIND";
const CHANGING: &str = "GET, HEAD, OPTIONS, PROPFIND, PUT, MKCOL, MOVE, DELETE";

/// `/host` and `/shared`.
pub async fn handle(
    State(working): State<Arc<Working>>,
    State(keys): State<Arc<Keys>>,
    request: Request,
) -> Result<Response> {
    let headers = request.headers();
    let method = request.method().clone();
    let via = request.extensions().get::<Via>();
    let caller = match auth::who(&keys, via, &method, request.uri(), headers) {
        Ok(caller) => caller,
        Err(refused) => {
            // A browser doesn't send a key. But the page has one, and then asks for what's here.
            if method == "GET" && header(headers, ACCEPT).contains("text/html") {
                let there = format!("{PAGE}{}", request.uri().path());
                return Ok(Redirect::temporary(&there).into_response());
            }
            return Err(refused);
        }
    };
    let (area, path) = read_address(request.uri().path()).ok_or_else(missing)?;
    let looks = ["GET", "HEAD", "PROPFIND", "OPTIONS"].contains(&method.as_str());
    let level = if looks { Level::Read } else { Level::Write };
    may(&caller.scopes, area, level)?;
    // To a key for some folders, the others aren't there.
    let opened = opened(&caller.scopes);
    if method.as_str() == "PROPFIND" {
        let depth = header(headers, HeaderName::from_static("depth")).to_owned();
        // A Mac asks the user first whether Starfen may look into some folders. Until then, this waits.
        let look = move || list(&working.places().only(opened), area, &path, &depth);
        return spawn_blocking(look).await.map_err(anyhow::Error::from)?;
    }
    let places = working.places().only(opened);
    match method.as_str() {
        "GET" | "HEAD" => {
            let file = places.find(area, &path).ok_or_else(missing)?;
            read(&file, request).await
        }
        "PUT" => write(&place(&places, area, &path, true)?, request).await,
        "MKCOL" => {
            fs::create_dir(place(&places, area, &path, false)?).map_err(failed)?;
            Ok(StatusCode::CREATED.into_response())
        }
        "MOVE" => {
            let from = place(&places, area, &path, false)?;
            if places.has_blocked(&from) {
                return Err(Error::forbidden("Something in this folder is blocked."));
            }
            // It can begin with any name that this computer has for a client.
            let to = header(headers, HeaderName::from_static("destination"));
            let to = to.parse::<Uri>().ok();
            let to = to.and_then(|to| read_address(to.path())).ok_or_else(|| {
                let message = "The 'Destination' is an address in /host or /shared.";
                Invalid::new("Destination", message)
            })?;
            may(&caller.scopes, to.0, Level::Write)?;
            let to = place(&places, to.0, &to.1, false)?;
            let overwrite = header(headers, HeaderName::from_static("overwrite"));
            rename(&from, &to, !overwrite.eq_ignore_ascii_case("f"))
        }
        "DELETE" => delete(&place(&places, area, &path, false)?),
        "OPTIONS" => {
            let may = places.place(area, &path, false)?.is_some();
            let allowed = if may { CHANGING } else { LOOKING };
            Ok(([("dav", "1"), ("allow", allowed)], ()).into_response())
        }
        _ => Err(Error::method_not_allowed()),
    }
}

/// What a link should lead to.
#[derive(Deserialize)]
pub struct Wanted {
    /// Its address in `/host` or `/shared`.
    file: String,
}

/// `POST /v1/links`. A link leads to no more than the key that asks for it does.
pub async fn link(
    State(working): State<Arc<Working>>,
    Extension(caller): Extension<Caller>,
    extract::Body(wanted): extract::Body<Wanted>,
) -> Result<Json<Value>> {
    let (area, path) = read_address(&wanted.file).ok_or_else(missing)?;
    may(&caller.scopes, area, Level::Read)?;
    let places = working.places().only(opened(&caller.scopes));
    let link = places.link(area, &path)?;
    let (key, path) = link.ok_or_else(missing)?;
    let url = write_address(Area::Link(&key), &path);
    Ok(Json(json!({ "object": "link", "url": url })))
}

/// What a link leads to.
pub async fn linked(
    State(working): State<Arc<Working>>,
    extract::Path((key, path)): extract::Path<(String, String)>,
    request: Request,
) -> Result<Response> {
    let headers = request.headers();
    // Here a page is in no sandbox, so it may only load what it shows. The browser says what for,
    // and a page can't change that. Whoever doesn't say gets nothing.
    let purpose = header(headers, HeaderName::from_static("sec-fetch-dest"));
    if is_apart(headers) && !SHOWN.contains(&purpose) {
        return Err(Error::forbidden("A page can't read other files."));
    }
    let file = working.places().find(Area::Link(&key), Path::new(&path));
    read(&file.ok_or_else(missing)?, request).await
}

/// Whether a key goes into this area at all, to look or to change. How far into it, `Places`
/// knows.
fn may(scopes: &Scopes, area: Area, level: Level) -> Result<()> {
    match scopes.touch(of(area), level) {
        true => Ok(()),
        false => Err(lacks(area, level)),
    }
}

/// What the scopes call the area that an address is in.
fn of(area: Area) -> scope::Area {
    match area {
        Area::Shared => scope::Area::Shared,
        Area::Host | Area::Link(_) => scope::Area::Host,
    }
}

/// The key has no scope for this.
fn lacks(area: Area, level: Level) -> Error {
    Error::scope(&scope::written(of(area), level))
}

/// The folders that a key lets its holder into. `None` is everything.
fn opened(scopes: &Scopes) -> Option<Vec<Opened>> {
    if scopes.is_all() {
        return None;
    }
    let mut all = Vec::new();
    for (area, shared) in [(scope::Area::Shared, true), (scope::Area::Host, false)] {
        for (level, change) in [(Level::Read, false), (Level::Write, true)] {
            all.extend(scopes.within(area, level).map(|folder| Opened {
                shared,
                folder: folder.map(Path::to_owned).unwrap_or_default(),
                change,
            }));
        }
    }
    Some(all)
}

/// Where an address such as `/shared/trip/plan.md` leads.
fn read_address(address: &str) -> Option<(Area<'static>, PathBuf)> {
    let address = percent_decode_str(address).collect();
    let address = PathBuf::from(OsString::from_vec(address));
    [Area::Host, Area::Shared].into_iter().find_map(|area| {
        let path = address.strip_prefix(start(area)).ok()?;
        Some((area, path.components().collect()))
    })
}

fn write_address(area: Area, path: &Path) -> String {
    let path = percent_encode(path.as_os_str().as_bytes(), PLAIN);
    format!("{}/{path}", start(area))
}

fn start(area: Area) -> String {
    match area {
        Area::Host => "/host".into(),
        Area::Shared => "/shared".into(),
        Area::Link(key) => format!("{LINKS}{key}"),
    }
}

fn missing() -> Error {
    Error::not_found("There is no such file here.")
}

/// Where a client wants to put something, or what it wants to take away, if it can. With `follow`,
/// a link leads to what's behind it.
fn place(places: &Places, area: Area, path: &Path, follow: bool) -> Result<PathBuf> {
    if let Some(place) = places.place(area, path, follow)? {
        return Ok(place);
    }
    // The owner could. So it's this key that isn't for it.
    if places.for_all().place(area, path, follow)?.is_some() {
        return Err(lacks(area, Level::Write));
    }
    let is_there = |path: &Path| places.find(area, path).is_some();
    Err(
        match is_there(path) || path.parent().is_some_and(is_there) {
            true => Error::forbidden("This can only be looked at."),
            false => Error::conflict("There is no such folder here."),
        },
    )
}

/// Whether this came to `localhost`, which to a browser is another site than the app at
/// 127.0.0.1: a page there gets storage of its own, and can show other files but not read them.
fn is_apart(headers: &HeaderMap) -> bool {
    header(headers, HOST).split(':').next() == Some("localhost")
}

/// Make a file, or replace it. With `if-match`, it must still be the version that the client knows,
/// and with `if-none-match: *`, there must be none yet.
async fn write(place: &Path, request: Request) -> Result<Response> {
    let old = fs::metadata(place).ok();
    if old.as_ref().is_some_and(Metadata::is_dir) {
        return Err(Error::method_not_allowed());
    }
    let headers = request.headers();
    let is_expected = match (header(headers, IF_MATCH), header(headers, IF_NONE_MATCH)) {
        ("", "*") => old.is_none(),
        ("", _) => true,
        (known, _) => old.as_ref().is_some_and(|old| version(old) == known),
    };
    if !is_expected {
        return Err(Error::changed());
    }
    // It's complete before it takes the place of the old one, so nobody ever reads half of it.
    let name = place.file_name().unwrap_or_default().to_string_lossy();
    let draft = place.with_file_name(format!(".{name}.{}", random_hex::<4>()));
    let mut saved = save(&draft, request.into_body(), old.as_ref()).await;
    if saved.is_ok() {
        saved = fs::rename(&draft, place);
    }
    if let Err(error) = saved {
        let _ = fs::remove_file(&draft);
        return Err(failed(error));
    }
    let status = match old {
        Some(_) => StatusCode::NO_CONTENT,
        None => StatusCode::CREATED,
    };
    let version = version(&fs::metadata(place).map_err(failed)?);
    Ok((status, [(ETAG, version)]).into_response())
}

async fn save(draft: &Path, body: Body, old: Option<&Metadata>) -> io::Result<()> {
    let file = File::create_new(draft).await?;
    if let Some(old) = old {
        file.set_permissions(old.permissions()).await?;
    }
    let mut file = writer(file);
    let mut body = body.into_data_stream();
    while let Some(part) = body.next().await {
        file.write_all(&part.map_err(io::Error::other)?).await?;
    }
    file.flush().await
}

/// Files come in thousands of small parts. Each time that something is written, another thread does
/// it, so that is only done once there's enough.
pub(super) fn writer(file: File) -> BufWriter<File> {
    BufWriter::with_capacity(512 << 10, file)
}

/// A folder has to be empty. The standard would also allow to delete everything in it, but that's
/// too easy to regret.
fn delete(place: &Path) -> Result<Response> {
    let kind = fs::symlink_metadata(place).map_err(failed)?;
    let deleted = if kind.is_dir() {
        fs::remove_dir(place)
    } else {
        fs::remove_file(place)
    };
    deleted.map_err(failed)?;
    Ok(StatusCode::NO_CONTENT.into_response())
}

/// Give something another name or place. With `replace`, that can be the one of another file, or of
/// a folder with nothing in it.
fn rename(from: &Path, to: &Path, replace: bool) -> Result<Response> {
    let what = fs::symlink_metadata(from).map_err(failed)?;
    let old = fs::symlink_metadata(to).ok();
    // On a Mac, a name in other letters, large or small, is still that of the same file.
    let old = old.filter(|old| (old.dev(), old.ino()) != (what.dev(), what.ino()));
    if old.is_some() && !replace {
        return Err(Error::changed());
    }
    fs::rename(from, to).map_err(failed)?;
    let status = match old {
        Some(_) => StatusCode::NO_CONTENT,
        None => StatusCode::CREATED,
    };
    Ok(status.into_response())
}

/// Why something didn't work.
fn failed(error: io::Error) -> Error {
    match error.kind() {
        ErrorKind::NotFound => missing(),
        ErrorKind::AlreadyExists => Error::method_not_allowed(),
        ErrorKind::DirectoryNotEmpty => Error::conflict("This folder isn't empty."),
        ErrorKind::CrossesDevices => Error::conflict("It can't go to another disk."),
        ErrorKind::InvalidInput | ErrorKind::IsADirectory | ErrorKind::NotADirectory => {
            Error::conflict("It can't go there.")
        }
        ErrorKind::PermissionDenied | ErrorKind::ReadOnlyFilesystem => {
            Error::forbidden("This computer doesn't let Starfen do that here.")
        }
        // On a Mac, that has to be text.
        _ if error.raw_os_error() == Some(Errno::ILSEQ.raw_os_error()) => {
            Error::conflict("It can't have this name.")
        }
        ErrorKind::InvalidFilename => Error::conflict("It can't have this name."),
        _ => anyhow::Error::from(error).into(),
    }
}

pub(super) async fn read(file: &Path, request: Request) -> Result<Response> {
    if !file.is_file() {
        return Err(Error::not_found("This is a folder. PROPFIND lists it."));
    }
    let is_apart = is_apart(request.headers());
    let changed = file.metadata().and_then(|about| about.modified());
    let mut response = if changed.is_ok_and(|changed| changed < UNIX_EPOCH) {
        // The other one can't write down such a day, and ends without an answer. Hardly any is that old.
        Response::new(tokio::fs::read(file).await.map_err(failed)?.into())
    } else {
        let response = ServeFile::new(file).try_call(request).await;
        response.map_err(anyhow::Error::from)?.map(Body::new)
    };
    let headers = response.headers_mut();
    let kind = header(headers, CONTENT_TYPE).to_owned();
    if kind.starts_with("text/") && !kind.contains("charset") {
        let kind = format!("{kind}; charset=utf-8");
        headers.insert(
            CONTENT_TYPE,
            HeaderValue::from_str(&kind).expect("it was valid before"),
        );
    }
    // Browsers don't show a PDF in a sandbox. It can't run anything anyway.
    if kind != "application/pdf" && !(is_apart && kind.starts_with("text/html")) {
        headers.insert(CONTENT_SECURITY_POLICY, HeaderValue::from_static(SANDBOX));
    }
    headers.insert(X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    // The key is in the address, so don't tell that to other sites.
    headers.insert(REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
    headers.insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    Ok(response)
}

fn header(headers: &HeaderMap, name: HeaderName) -> &str {
    let value = headers.get(name).and_then(|value| value.to_str().ok());
    value.unwrap_or_default()
}

/// A file has another version whenever it was changed.
fn version(metadata: &Metadata) -> String {
    let changed = metadata.modified().unwrap_or(UNIX_EPOCH);
    let age = changed.duration_since(UNIX_EPOCH).unwrap_or_default();
    format!("\"{}\"", age.as_nanos())
}

/// What a file or folder is, and what's in it.
fn list(places: &Places, area: Area, path: &Path, depth: &str) -> Result<Response> {
    let kind = [(CONTENT_TYPE, "application/xml; charset=utf-8")];
    // Everything below a folder would be too much. The standard allows to refuse that.
    if !["0", "1"].contains(&depth) {
        let error = r#"<D:error xmlns:D="DAV:"><D:propfind-finite-depth/></D:error>"#;
        return Ok((StatusCode::FORBIDDEN, kind, error).into_response());
    }
    let mut body = r#"<D:multistatus xmlns:D="DAV:">"#.to_owned();
    let place = places.find(area, path).ok_or_else(|| {
        // Whoever gets to all of the shared folder hears what's wrong with it, and can choose another.
        let is_shared = area == Area::Shared && path.as_os_str().is_empty();
        let why = is_shared.then(|| places.unshared()).flatten();
        why.map_or_else(missing, Error::not_found)
    })?;
    let about = fs::metadata(&place).map_err(failed)?;
    describe(&mut body, area, path, &about);
    if depth == "1" && about.is_dir() {
        for entry in fs::read_dir(&place).map_err(failed)?.flatten() {
            let path = path.join(entry.file_name());
            // Something can be blocked, a link to nowhere, or deleted just now.
            if let Some(about) = places.look(area, &path, &entry) {
                describe(&mut body, area, &path, &about);
            }
        }
    }
    body += "</D:multistatus>";
    Ok((StatusCode::MULTI_STATUS, kind, body).into_response())
}

fn describe(body: &mut String, area: Area, path: &Path, about: &Metadata) {
    let address = write_address(area, path);
    let _ = write!(body, "<D:response><D:href>{address}");
    let _ = if about.is_dir() {
        // A folder ends with a slash, and the first one already does.
        let slash = if address.ends_with('/') { "" } else { "/" };
        write!(
            body,
            "{slash}</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype>"
        )
    } else {
        let size = about.len();
        write!(
            body,
            "</D:href><D:propstat><D:prop><D:resourcetype/><D:getcontentlength>{size}</D:getcontentlength>"
        )
    };
    if let Ok(changed) = about.modified() {
        // It can't write down a day before that one.
        let changed = httpdate::fmt_http_date(changed.max(UNIX_EPOCH));
        let version = version(about);
        let _ = write!(
            body,
            "<D:getlastmodified>{changed}</D:getlastmodified><D:getetag>{version}</D:getetag>"
        );
    }
    *body += "</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>";
}
