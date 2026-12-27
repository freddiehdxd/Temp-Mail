defmodule TempmailWeb.EmailHelpers do
  @moduledoc """
  Helpers for displaying received email content.

  Senders often include an empty `text/plain` part alongside the real HTML
  body, so blank strings must be treated the same as missing parts. HTML
  bodies are rendered inside a sandboxed iframe (see `email_srcdoc/1`) so
  attacker-controlled markup can't run scripts in the app's origin.
  """

  @doc "Returns the value, or nil when it is nil or blank."
  def presence(nil), do: nil

  def presence(value) when is_binary(value) do
    if String.trim(value) == "", do: nil, else: value
  end

  @doc "True when the email has a non-blank HTML body."
  def email_html?(email), do: presence(email["html"]) != nil

  @doc """
  HTML document for the viewer iframe's `srcdoc`.

  The `<base target>` makes links open in a new tab, which is the only kind
  of navigation the iframe's sandbox (`allow-popups`) permits.
  """
  def email_srcdoc(email) do
    ~s(<base target="_blank">) <> (email["html"] || "")
  end

  # Keep remote resources off until the reader explicitly opts in.
  def private_srcdoc(email) do
    ~s(<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: cid:; style-src 'unsafe-inline'; font-src data:">) <>
      ~s(<meta name="referrer" content="no-referrer">) <> email_srcdoc(email)
  end

  @doc "Extract an unambiguous code near a verification label, never a bare order number."
  def verification_code(email) do
    body = presence(email["text"]) || strip_tags(email["html"] || "")
    text = (email["subject"] || "") <> " " <> String.slice(body, 0, 2000)

    label =
      ~r/\b(?:code|passcode|otp|pin|código|codice|código de verificación|验证码|驗證碼|認証コード|인증번호|код)\b/iu

    matches = Regex.split(label, text, include_captures: true)

    # Limit the match to numbers adjacent to an explicit code label. Ignore
    # unrelated numbers such as years, invoice numbers and tracking IDs.
    matches
    |> Enum.chunk_every(3, 2, :discard)
    |> Enum.flat_map(fn [before, _, after_label] ->
      leading =
        Regex.run(
          ~r/\b([0-9]{4,8})\s+(?:is your |is the )?(?:verification |security |login |sign-in |one-time )?$/iu,
          before, capture: :all_but_first)

      trailing =
        Regex.run(~r/^[\s:：#–—-]*(?:is\s*)?[:：\s]*([0-9]{4,8})\b/iu, after_label,
          capture: :all_but_first
        )

      (leading || []) ++ (trailing || [])
    end)
    |> Enum.uniq()
    |> case do
      [code] -> code
      _ -> nil
    end
  end

  @doc "Plain-text snippet for inbox list rows."
  def email_preview(email) do
    (presence(email["text"]) || strip_tags(email["html"] || ""))
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, 100)
  end

  defp strip_tags(html) do
    html
    |> String.replace(~r/<(script|style|title)[^>]*>.*?<\/\1>/is, " ")
    |> String.replace(~r/<[^>]*>/, " ")
  end
end
