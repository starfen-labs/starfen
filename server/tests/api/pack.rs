//! Answers that go out small: clients look again and again whether something is new.

use std::io::Read;

use axum::{
    body::Body,
    http::{HeaderMap, Request, StatusCode, header},
};
use flate2::read::GzDecoder;
use http_body_util::BodyExt;
use scenarios::scenario;
use serde_json::json;
use tower::ServiceExt;

use super::server::{Server, id};

impl Server {
    /// What a client gets, byte for byte.
    async fn bytes(&self, path: &str, more: &[(&str, &str)]) -> (StatusCode, HeaderMap, Vec<u8>) {
        self.bytes_by("GET", path, more).await
    }

    async fn bytes_by(
        &self,
        method: &str,
        path: &str,
        more: &[(&str, &str)],
    ) -> (StatusCode, HeaderMap, Vec<u8>) {
        let headers = [&[self.auth()], more].concat();
        self.bytes_for(method, path, &headers).await
    }

    /// The same for someone who says only this.
    async fn bytes_for(
        &self,
        method: &str,
        path: &str,
        headers: &[(&str, &str)],
    ) -> (StatusCode, HeaderMap, Vec<u8>) {
        let mut request = Request::builder()
            .method(method)
            .uri(path)
            .header("host", "127.0.0.1:7827");
        for (name, value) in headers {
            request = request.header(*name, *value);
        }
        let request = request.body(Body::empty()).unwrap();
        let response = self.network().oneshot(request).await.unwrap();
        let (head, body) = response.into_parts();
        let body = body.collect().await.unwrap().to_bytes();
        (head.status, head.headers, body.to_vec())
    }
}

#[tokio::test]
async fn who_has_an_answer_already_gets_only_that_word() {
    let server = Server::start();
    let list = "/v1/conversations";
    server.conversation(&["one"]).await;
    let (status, first, body) = server.bytes(list, &[]).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(first[header::CACHE_CONTROL], "private, no-cache");
    let tag = first[header::ETAG].to_str().unwrap();

    // It is the same answer for as long as nothing happens, also among several that a client has.
    for has in [tag, &format!("W/\"another\", {tag}"), "*"] {
        let (status, again, nothing) = server.bytes(list, &[("if-none-match", has)]).await;
        assert_eq!(status, StatusCode::NOT_MODIFIED, "{has}");
        assert_eq!(again[header::ETAG], tag);
        assert!(nothing.is_empty() && !again.contains_key(header::CONTENT_TYPE));
    }

    server.conversation(&["two"]).await;
    let (status, second, longer) = server.bytes(list, &[("if-none-match", tag)]).await;
    assert_eq!(status, StatusCode::OK);
    assert_ne!(second[header::ETAG], tag);
    assert!(longer.len() > body.len());

    // What isn't there has no tag, and neither has what a request made.
    let (status, none, _) = server.bytes("/v1/conversations/none", &[]).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert!(!none.contains_key(header::ETAG));
    let (_, made, _) = server.call("POST", list, &[server.auth()], None).await;
    assert!(!made.contains_key(header::ETAG));
}

#[tokio::test]
async fn a_long_answer_is_compressed_for_whoever_reads_that() {
    let server = Server::start();
    let news = &scenario()["work.news"];
    let items = format!("{}/items", server.conversation(&[&news.repeat(200)]).await);
    let (_, plain, body) = server.bytes(&items, &[]).await;
    assert!(!plain.contains_key(header::CONTENT_ENCODING));
    assert_eq!(plain[header::VARY], "accept-encoding");

    let reads = [("accept-encoding", "br, gzip;q=0.8")];
    let (_, packed, small) = server.bytes(&items, &reads).await;
    assert_eq!(packed[header::CONTENT_ENCODING], "gzip");
    assert_eq!(packed[header::ETAG], plain[header::ETAG]);
    assert!(
        small.len() * 10 < body.len(),
        "{} of {}",
        small.len(),
        body.len()
    );
    let mut whole = Vec::new();
    GzDecoder::new(&small[..]).read_to_end(&mut whole).unwrap();
    assert_eq!(whole, body);

    // Whoever refuses it, and what is short, gets it as it is.
    let (_, refused, _) = server
        .bytes(&items, &[("accept-encoding", "gzip;q=0")])
        .await;
    assert!(!refused.contains_key(header::CONTENT_ENCODING));
    let (_, short, _) = server.bytes("/v1/states", &reads).await;
    assert!(!short.contains_key(header::CONTENT_ENCODING));
}

/// It's all in one file, and a phone that is on its way reads it as well.
#[tokio::test]
async fn the_page_for_a_browser_is_compressed_too() {
    let server = Server::start();
    // A browser that opens the address of a folder has no key there.
    for path in ["/", "/shared/"] {
        let reads = [("accept", "text/html"), ("accept-encoding", "gzip")];
        let (_, _, plain) = server.bytes_for("GET", path, &reads[..1]).await;
        let (status, headers, small) = server.bytes_for("GET", path, &reads).await;
        assert_eq!(status, StatusCode::OK);
        assert_eq!(headers[header::CONTENT_ENCODING], "gzip");
        // The scripts in it may only run this time, so nobody keeps it.
        assert_eq!(headers[header::CACHE_CONTROL], "no-store");
        assert!(!headers.contains_key(header::ETAG));
        assert!(
            small.len() * 3 < plain.len(),
            "{} of {}",
            small.len(),
            plain.len()
        );
        let mut whole = String::new();
        GzDecoder::new(&small[..])
            .read_to_string(&mut whole)
            .unwrap();
        assert!(whole.ends_with("</html>\n") && whole.len() == plain.len());
    }
}

/// A folder can hold thousands of files, and its list says much the same about each.
#[tokio::test]
async fn the_list_of_a_folder_is_compressed_too() {
    let server = Server::start();
    let shared = tempfile::tempdir().unwrap();
    let name = &scenario()["files.data"];
    for number in 0..300 {
        std::fs::write(shared.path().join(format!("{number} {name}")), "{}").unwrap();
    }
    let body = json!({ "shared": shared.path() });
    let (status, _) = server.post("/v1/machine", body).await;
    assert_eq!(status, StatusCode::OK);

    let depth = ("depth", "1");
    let (_, _, plain) = server.bytes_by("PROPFIND", "/shared/", &[depth]).await;
    let reads = [depth, ("accept-encoding", "gzip")];
    let (status, headers, small) = server.bytes_by("PROPFIND", "/shared/", &reads).await;
    assert_eq!(status, StatusCode::MULTI_STATUS);
    assert_eq!(headers[header::CONTENT_ENCODING], "gzip");
    assert!(
        small.len() * 8 < plain.len(),
        "{} of {}",
        small.len(),
        plain.len()
    );
    let mut whole = Vec::new();
    GzDecoder::new(&small[..]).read_to_end(&mut whole).unwrap();
    assert_eq!(whole, plain);
    // A file in there still goes out as it is.
    let file = format!("/shared/0%20{name}");
    let (status, headers, body) = server.bytes(&file, &reads[1..]).await;
    assert_eq!((status, &body[..]), (StatusCode::OK, &b"{}"[..]));
    assert!(!headers.contains_key(header::CONTENT_ENCODING));
}

/// Whoever has a folder open asks for it every few seconds, and most times nothing in it is new.
#[tokio::test]
async fn who_has_the_list_of_a_folder_hears_whether_it_changed() {
    let server = Server::start();
    let shared = tempfile::tempdir().unwrap();
    let file = shared.path().join(&scenario()["files.data"]);
    std::fs::write(&file, "{}").unwrap();
    let body = json!({ "shared": shared.path() });
    let (status, _) = server.post("/v1/machine", body).await;
    assert_eq!(status, StatusCode::OK);

    let depth = ("depth", "1");
    let (status, first, _) = server.bytes_by("PROPFIND", "/shared/", &[depth]).await;
    assert_eq!(status, StatusCode::MULTI_STATUS);
    let tag = first[header::ETAG].to_str().unwrap();
    let has = [depth, ("if-none-match", tag)];
    let (status, again, nothing) = server.bytes_by("PROPFIND", "/shared/", &has).await;
    assert_eq!(status, StatusCode::PRECONDITION_FAILED);
    assert_eq!(again[header::ETAG], tag);
    assert!(nothing.is_empty());

    // A file that got longer counts too, though the folder itself is as it was.
    std::fs::write(&file, "[{}]").unwrap();
    let (status, second, list) = server.bytes_by("PROPFIND", "/shared/", &has).await;
    assert_eq!(status, StatusCode::MULTI_STATUS);
    assert_ne!(second[header::ETAG], tag);
    let list = String::from_utf8(list).unwrap();
    assert!(list.contains("<D:getcontentlength>4<"), "{list}");
}

/// A file that the user gave has a date of its own, and can be read in parts, whatever is in it.
#[tokio::test]
async fn files_go_out_as_they_are() {
    let server = Server::start();
    let s = scenario();
    let data = json!([s["work.news"].repeat(200)]).to_string();
    let (_, file) = server
        .upload(&s["files.data"], data.as_bytes(), Some("user_data"))
        .await;
    let content = format!("/v1/files/{}/content", id(&file));
    let reads = [("accept-encoding", "gzip")];
    let (status, headers, body) = server.bytes(&content, &reads).await;
    assert_eq!((status, body), (StatusCode::OK, data.into_bytes()));
    assert!(!headers.contains_key(header::CONTENT_ENCODING));
    let tag = headers.get(header::ETAG).map(|tag| tag.to_str().unwrap());
    assert!(!tag.is_some_and(|tag| tag.starts_with("W/")), "{tag:?}");
    let part = [("range", "bytes=0-1")];
    let (status, _, body) = server.bytes(&content, &part).await;
    assert_eq!(
        (status, &body[..]),
        (StatusCode::PARTIAL_CONTENT, &b"[\""[..])
    );
}
