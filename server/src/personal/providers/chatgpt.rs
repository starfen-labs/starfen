//! Sign in with ChatGPT, so the user's plan pays for the models. Its tokens stay in a file only
//! this user can read. <https://developers.openai.com/siwc/token-sharing-open-source>

use std::time::Duration;

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD as BASE64};
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode, decode_header, jwk::Jwk};
use reqwest::{Client, Url};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

use super::{Trouble, openai::refused};
use crate::{objects::now, random::random_hex};

/// What we ask for. The last one lets the plan pay.
const SCOPES: &str =
    "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct";
const PLAN: &str = "chatgpt.tokens.use.direct";

/// A user who is new here starts with this. OpenAI then makes an ID only for them and this computer.
const NEWCOMER: &str = "dynamic_agent_client";

/// How many seconds the user can take to sign in.
const PATIENCE: i64 = 30 * 60;

/// With these, the tokens are no longer good for anything.
const LOST: [&str; 6] = [
    "invalid_grant",
    "invalid_refresh_token",
    "token_expired",
    "refresh_token_expired",
    "refresh_token_invalidated",
    "refresh_token_reused",
];

/// Where OpenAI is. Only tests have another one.
#[derive(Clone, Debug)]
pub struct OpenAi {
    pub auth: String,
    pub api: String,
}

impl Default for OpenAi {
    fn default() -> Self {
        Self {
            auth: "https://auth.openai.com".into(),
            api: "https://api.openai.com/v1".into(),
        }
    }
}

/// Everything about the user's sign-in. After signing out, only the first few are left, to sign in
/// to the same account again.
#[derive(Clone, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct Account {
    /// An ID that this computer made for itself.
    host: String,
    /// The one that OpenAI made for this user on this computer.
    client: Option<String>,
    subject: Option<String>,
    pub email: Option<String>,
    id_token: Option<String>,
    pub access: Option<String>,
    refresh: Option<String>,
    pub expires_at: i64,
    scope: String,
}

impl Account {
    /// Whether the user's plan may pay for what we ask.
    pub fn has_plan(&self) -> bool {
        self.scope.split(' ').any(|one| one == PLAN)
    }

    pub fn sign_out(&mut self) {
        *self = Self {
            host: self.host.clone(),
            client: self.client.take(),
            subject: self.subject.take(),
            email: self.email.take(),
            ..Self::default()
        };
    }

    /// Whether OpenAI takes both for the same registration.
    pub fn is_same(&self, other: &Self) -> bool {
        self.client == other.client
    }

    /// Someone else on the same computer.
    pub fn another(&self) -> Self {
        Self {
            host: self.host.clone(),
            ..Self::default()
        }
    }

    /// Whether someone signed in with it at some time, so OpenAI knows it.
    pub fn is_known(&self) -> bool {
        self.client.is_some()
    }

    /// Whether both are the same ChatGPT account.
    pub fn is_same_person(&self, other: &Self) -> bool {
        self.subject.is_some() && self.subject == other.subject
    }
}

/// A sign-in that the user began. OpenAI hasn't sent them back yet. These are kept with the tokens,
/// so the user can still finish if the server was restarted in between.
#[derive(Deserialize, Serialize)]
pub struct Attempt {
    state: String,
    nonce: String,
    verifier: String,
    callback: String,
    client: Option<String>,
    /// It's for someone else than before.
    pub is_another: bool,
    /// The source that it's for, if not `chatgpt`. Someone else becomes a new one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub provider: Option<String>,
    began: i64,
}

impl Attempt {
    /// Any page could send the user here. Only OpenAI knows the state of the attempt.
    pub fn is_answered_by(&self, back: &Callback) -> bool {
        let state = back.state.as_deref().unwrap_or_default();
        state.as_bytes().ct_eq(self.state.as_bytes()).into()
    }

    /// Whether the user can still finish it.
    pub fn is_fresh(&self) -> bool {
        now() - self.began < PATIENCE
    }
}

/// What OpenAI sends the user back with.
#[derive(Deserialize)]
pub struct Callback {
    state: Option<String>,
    code: Option<String>,
    client_id: Option<String>,
    error: Option<String>,
    error_description: Option<String>,
}

#[derive(Deserialize)]
struct Tokens {
    access_token: String,
    refresh_token: Option<String>,
    id_token: Option<String>,
    expires_in: i64,
    scope: Option<String>,
}

#[derive(Deserialize)]
struct Claims {
    sub: String,
    email: Option<String>,
    nonce: Option<String>,
}

impl OpenAi {
    /// The page where the user signs in. OpenAI then sends them back to `callback`. With
    /// `is_another`, it's for someone else. Until they're here, nothing changes for `account`.
    pub fn invite(
        &self,
        account: &mut Account,
        callback: String,
        is_another: bool,
    ) -> Result<(String, Attempt), Trouble> {
        if account.host.is_empty() {
            account.host = format!("urn:uuid:{}", uuid());
        }
        let account = match is_another {
            true => account.another(),
            false => account.clone(),
        };
        let attempt = Attempt {
            state: random_hex::<32>(),
            nonce: random_hex::<32>(),
            verifier: random_hex::<32>(),
            callback,
            client: account.client.clone(),
            is_another,
            provider: None,
            began: now(),
        };
        let challenge = BASE64.encode(Sha256::digest(&attempt.verifier));
        let mut query = vec![
            ("client_id", attempt.client.as_deref().unwrap_or(NEWCOMER)),
            ("ext_agent_host_id", &account.host),
            ("response_type", "code"),
            ("redirect_uri", &attempt.callback),
            ("scope", SCOPES),
            ("resource", &self.api),
            ("state", &attempt.state),
            ("nonce", &attempt.nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", &challenge),
        ];
        match &attempt.client {
            // This is what the user sees there. They can change it.
            None => query.push(("agent_name_hint", "Starfen")),
            Some(_) => {
                query.extend(account.id_token.as_deref().map(|it| ("id_token_hint", it)));
                query.extend(account.email.as_deref().map(|it| ("login_hint", it)));
            }
        }
        let page = format!("{}/api/accounts/authorize", self.auth);
        let page = Url::parse_with_params(&page, query).map_err(lasting)?;
        Ok((page.into(), attempt))
    }

    /// The user is back. Get the tokens, and make sure that they are for the same user.
    pub async fn welcome(
        &self,
        http: &Client,
        account: &Account,
        attempt: &Attempt,
        back: &Callback,
    ) -> Result<Account, Trouble> {
        if !attempt.is_answered_by(back) || !attempt.is_fresh() {
            return Err(Trouble::Lasting(
                "That sign-in is too old. Try again.".into(),
            ));
        }
        if let Some(error) = &back.error {
            let message = match (error.as_str(), &back.error_description) {
                ("access_denied", _) => "You said no to ChatGPT, so nothing changed.".into(),
                (_, Some(reason)) => format!("ChatGPT didn't let you in: {reason}"),
                _ => format!("ChatGPT didn't let you in: {error}"),
            };
            return Err(Trouble::Lasting(message));
        }
        let client = match (&attempt.client, &back.client_id) {
            (Some(known), Some(other)) if known != other => None,
            (known, new) => known.as_ref().or(new.as_ref()),
        };
        let (Some(client), Some(code)) = (client, &back.code) else {
            let message = "ChatGPT sent you back without what's needed. Try again.";
            return Err(Trouble::Lasting(message.into()));
        };
        let form = [
            ("grant_type", "authorization_code"),
            ("client_id", client),
            ("code", code),
            ("code_verifier", &attempt.verifier),
            ("redirect_uri", &attempt.callback),
            ("resource", &self.api),
        ];
        let tokens = self.tokens(http, &form).await?;
        let Some(id_token) = tokens.id_token else {
            return Err(Trouble::Lasting("ChatGPT didn't say who you are.".into()));
        };
        let claims = self.check(http, &id_token, client).await?;
        if claims.nonce.as_ref() != Some(&attempt.nonce) {
            return Err(Trouble::Lasting(
                "That sign-in wasn't for this one. Try again.".into(),
            ));
        }
        if account
            .subject
            .as_ref()
            .is_some_and(|known| *known != claims.sub)
        {
            let message = "That's another account. To use it too, add it with “Add models”.";
            return Err(Trouble::Lasting(message.into()));
        }
        Ok(Account {
            host: account.host.clone(),
            client: Some(client.clone()),
            subject: Some(claims.sub),
            email: claims.email,
            id_token: Some(id_token),
            access: Some(tokens.access_token),
            refresh: tokens.refresh_token,
            expires_at: now() + tokens.expires_in,
            scope: tokens.scope.unwrap_or_default(),
        })
    }

    /// Get new tokens for old ones. Each can be used only once.
    pub async fn renew(&self, http: &Client, account: &Account) -> Result<Account, Trouble> {
        let (Some(client), Some(refresh)) = (&account.client, &account.refresh) else {
            return Err(Trouble::SignedOut);
        };
        let form = [
            ("grant_type", "refresh_token"),
            ("client_id", client),
            ("refresh_token", refresh),
            ("resource", &self.api),
        ];
        let tokens = self.tokens(http, &form).await?;
        Ok(Account {
            access: Some(tokens.access_token),
            refresh: tokens.refresh_token.or_else(|| account.refresh.clone()),
            expires_at: now() + tokens.expires_in,
            scope: tokens.scope.unwrap_or_else(|| account.scope.clone()),
            ..account.clone()
        })
    }

    /// Tell OpenAI that these tokens shouldn't work any longer. `false` if it didn't hear that.
    pub async fn revoke(&self, http: &Client, account: &Account) -> bool {
        let (Some(client), Some(refresh)) = (&account.client, &account.refresh) else {
            return true;
        };
        let form = [
            ("token", refresh.as_str()),
            ("token_type_hint", "refresh_token"),
            ("client_id", client),
        ];
        let page = format!("{}/api/accounts/oauth/revoke", self.auth);
        let request = http.post(page).form(&form).timeout(Duration::from_secs(15));
        let answer = request.send().await;
        answer.is_ok_and(|answer| answer.status().is_success())
    }

    async fn tokens(&self, http: &Client, form: &[(&str, &str)]) -> Result<Tokens, Trouble> {
        let page = format!("{}/api/accounts/oauth/token", self.auth);
        let request = http.post(page).form(form).timeout(Duration::from_secs(30));
        // The address could be in the error, but the tokens never are.
        let answer = request.send().await.map_err(passing)?;
        let status = answer.status();
        let body = answer.bytes().await.map_err(passing)?;
        if status.is_success() {
            return serde_json::from_slice(&body).map_err(lasting);
        }
        let body: Value = serde_json::from_slice(&body).unwrap_or_default();
        let error = &body["error"];
        let code = error["code"]
            .as_str()
            .or(error.as_str())
            .unwrap_or_default();
        Err(match LOST.contains(&code) {
            true => Trouble::SignedOut,
            false => refused(status, &body),
        })
    }

    /// Who the user is, if OpenAI really signed this, and only for us.
    async fn check(&self, http: &Client, token: &str, client: &str) -> Result<Claims, Trouble> {
        let page = format!("{}/.well-known/jwks.json", self.auth);
        let request = http.get(page).timeout(Duration::from_secs(30));
        let keys: Value = request
            .send()
            .await
            .map_err(passing)?
            .json()
            .await
            .map_err(passing)?;
        let signed_by = decode_header(token).map_err(lasting)?.kid;
        let mut keys = keys["keys"].as_array().into_iter().flatten();
        let key = keys.find(|key| key["kid"].as_str() == signed_by.as_deref());
        let key: Jwk = Jwk::deserialize(key.unwrap_or(&Value::Null)).map_err(lasting)?;
        let mut rules = Validation::new(Algorithm::RS256);
        rules.set_issuer(&[&self.auth]);
        rules.set_audience(&[client]);
        rules.set_required_spec_claims(&["aud", "exp", "iss", "sub"]);
        let key = DecodingKey::from_jwk(&key).map_err(lasting)?;
        Ok(decode(token, &key, &rules).map_err(lasting)?.claims)
    }
}

fn passing(error: reqwest::Error) -> Trouble {
    Trouble::Passing(format!("ChatGPT can't be reached: {}", error.without_url()))
}

fn lasting(error: impl std::fmt::Display) -> Trouble {
    Trouble::Lasting(format!("ChatGPT answered with something else: {error}"))
}

/// A random one, as in RFC 9562.
fn uuid() -> String {
    let mut digits: Vec<_> = random_hex::<16>().chars().collect();
    digits[12] = '4';
    digits[16] = match digits[16].to_digit(16).unwrap_or_default() % 4 {
        0 => '8',
        1 => '9',
        2 => 'a',
        _ => 'b',
    };
    let part = |from: usize, to: usize| digits[from..to].iter().collect::<String>();
    let parts = [
        part(0, 8),
        part(8, 12),
        part(12, 16),
        part(16, 20),
        part(20, 32),
    ];
    parts.join("-")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_new_user_and_one_who_comes_back_are_sent_to_the_right_page() {
        let mut account = Account::default();
        let callback = "http://127.0.0.1:7827/auth/callback";
        let (page, attempt) = OpenAi::default()
            .invite(&mut account, callback.into(), false)
            .unwrap();
        assert!(page.starts_with(
            "https://auth.openai.com/api/accounts/authorize?client_id=dynamic_agent_client&"
        ));
        assert!(page.contains("agent_name_hint=Starfen") && page.contains(&attempt.state));
        assert!(
            !page.contains(&attempt.verifier),
            "the verifier has to stay here"
        );
        assert!(account.host.starts_with("urn:uuid:") && account.host.len() == 45);

        account.client = Some("oaiapp_1".into());
        let host = account.host.clone();
        let (page, _) = OpenAi::default()
            .invite(&mut account, callback.into(), false)
            .unwrap();
        assert!(page.contains("client_id=oaiapp_1") && !page.contains("agent_name_hint"));
        assert_eq!(account.host, host);

        let (page, _) = OpenAi::default()
            .invite(&mut account, callback.into(), true)
            .unwrap();
        assert!(page.contains("client_id=dynamic_agent_client"));
        assert_eq!(account.client.as_deref(), Some("oaiapp_1"));
    }
}
