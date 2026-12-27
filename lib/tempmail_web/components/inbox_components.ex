defmodule TempmailWeb.InboxComponents do
  use Phoenix.Component
  import TempmailWeb.CoreComponents
  import TempmailWeb.EmailHelpers

  attr :address, :string, required: true

  def address_text(assigns) do
    ~H"""
    <% [prefix, domain] = String.split(@address, "@", parts: 2) %>
    <span>{prefix}<wbr />@{domain}</span>
    """
  end

  # Local icons identify the reported sender domain, never authentication status.
  @brands ~w(amazon apple discord dropbox facebook figma github gitlab gmail google instagram netflix notion openai paypal pinterest reddit shopify slack spotify stripe tiktok twitch vercel x youtube zoom)
  @sender_marks Map.merge(Map.new(@brands, &{&1 <> ".com", &1}), %{
                  "notion.so" => "notion",
                  "zoom.us" => "zoom",
                  "twitch.tv" => "twitch",
                  "twitter.com" => "x",
                  "chatgpt.com" => "openai",
                  "accounts.google.com" => "google"
                })

  attr :from, :string, required: true

  def sender_logo(assigns) do
    from = String.downcase(String.trim(assigns.from || ""))

    domain =
      case String.split(from, "@") do
        [_, domain] -> domain
        _ -> ""
      end

    assigns =
      assign(assigns,
        mark: @sender_marks[domain],
        initial: String.upcase(String.first(from) || "?"),
        tone: :erlang.phash2(from, 5)
      )

    ~H"""
    <span class="tm-avatar" data-tone={@tone} data-mark={@mark} aria-hidden="true">
      <%= if @mark do %>
        <img src={"/images/senders/#{@mark}.svg"} width="23" height="23" loading="lazy" alt="" />
      <% else %>
        {@initial}
      <% end %>
    </span>
    """
  end

  attr :id, :string, required: true
  attr :value, :any, required: true
  attr :locale, :string, required: true

  def received(assigns) do
    parsed = if is_integer(assigns.value), do: DateTime.from_unix(assigns.value, :millisecond)
    assigns = assign(assigns, :date, parsed)

    ~H"""
    <%= case @date do %>
      <% {:ok, date} -> %>
        <time
          id={"received-#{@id}"}
          phx-hook="ReceivedTime"
          datetime={DateTime.to_iso8601(date)}
          data-local-time={@locale}
        >
          {Calendar.strftime(date, "%b %-d, %H:%M UTC")}
        </time>
      <% _ -> %>
        {@value}
    <% end %>
    """
  end

  attr :email, :map, required: true
  attr :locale, :string, required: true

  def inbox_row(assigns) do
    code = verification_code(assigns.email)
    preview = email_preview(assigns.email)
    assigns = assign(assigns, code: code, preview: preview)

    ~H"""
    <div id={"message-#{@email["id"]}"} class={["tm-row", @email["read"] != true && "is-new"]}>
      <button class="tm-open" phx-click="select" phx-value-id={@email["id"]}>
        <.sender_logo from={@email["from"]} />
        <span class="tm-summary">
          <strong dir="auto">{presence(@email["fromName"]) || @email["from"]}</strong>
          <span class="tm-subject" dir="auto">
            {@email["subject"] || TempmailWeb.I18n.t(@locale, "inbox.noSubject")}
          </span>
          <span :if={@preview != "" && !@code} class="tm-preview" dir="auto">{@preview}</span>
        </span>
        <span class="tm-when">
          <.icon :if={length(@email["attachments"] || []) > 0} name="hero-paper-clip" class="h-4 w-4" />
          <.received
            id={@email["id"]}
            value={@email["receivedAt"] || @email["received_at"]}
            locale={@locale}
          />
        </span>
      </button>
      <.code_button code={@code} id={@email["id"]} locale={@locale} />
    </div>
    """
  end

  attr :code, :string, required: true
  attr :id, :string, required: true
  attr :locale, :string, required: true

  def code_button(assigns) do
    ~H"""
    <button
      :if={@code}
      id={"copy-code-#{@id}"}
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes("data-success")}
      phx-hook="Clipboard"
      data-copy={@code}
      aria-label={TempmailWeb.I18n.t(@locale, "common.copy","Copy") <> " " <> @code}
      class="tm-code"
    >
      {@code} <.icon name="hero-square-2-stack" class="h-4 w-4" />
    </button>
    """
  end

  attr :email, :map, required: true
  attr :locale, :string, required: true
  attr :remote_images, :boolean, required: true

  def message_body(assigns) do
    ~H"""
    <div class="tm-body">
      <.code_button code={verification_code(@email)} id={@email["id"]} locale={@locale} />
      <%= if email_html?(@email) do %>
        <button :if={!@remote_images} phx-click="load_images" class="text-indigo-600">
          <.icon name="hero-photo" class="h-4 w-4" /> Load external images
        </button>
        <iframe
          sandbox="allow-popups allow-popups-to-escape-sandbox"
          referrerpolicy="no-referrer"
          srcdoc={if @remote_images, do: email_srcdoc(@email), else: private_srcdoc(@email)}
          title="Email content"
          class="h-[440px] w-full border-0 bg-white"
        >
        </iframe>
      <% else %>
        <pre class="whitespace-pre-wrap py-6 font-sans text-sm">{presence(@email["text"]) || "No content"}</pre>
      <% end %>
    </div>
    """
  end
end
