defmodule TempmailWeb.HomeLive do
  use TempmailWeb, :live_view

  import TempmailWeb.InboxComponents
  import TempmailWeb.EmailHelpers, only: [presence: 1]
  import TempmailWeb.HomeGuide

  alias Tempmail.Mail

  @impl true
  def mount(params, _session, socket) do
    locale = params["locale"] || "en"
    TempmailWeb.I18n.set_locale(locale)

    socket =
      socket
      |> assign(:locale, locale)
      |> assign(:html_lang, locale)
      |> assign(:temp_email, nil)
      |> assign(:emails, [])
      |> assign(:selected_email, nil)
      |> assign(:ttl, 0)
      |> assign(:domains, Mail.list_active_domains())
      |> assign(:remote_images, false)
      |> assign(:expired, false)
      |> assign(:recent, [])
      |> assign(:error, nil)
      |> assign(:tick_ref, nil)
      |> assign(:seo_page, :home)
      |> assign(:total_stats, Mail.total_stats())
      |> assign(
        :page_title,
        TempmailWeb.I18n.t(
          locale,
          "home.title",
          "Free Temporary Email - Disposable Inbox in Seconds"
        )
      )
      |> assign(
        :meta_description,
        TempmailWeb.I18n.t(
          locale,
          "home.description",
          "Generate a free temporary email address that deletes itself after 10 minutes - or keep it up to 30 days with a free account. Real-time inbox, no registration."
        )
      )
      |> assign(
        :og_title,
        TempmailWeb.I18n.t(
          locale,
          "home.title",
          "Free Temporary Email - Disposable Inbox in Seconds"
        )
      )
      |> assign(
        :og_description,
        TempmailWeb.I18n.t(
          locale,
          "home.description",
          "Generate a free temporary email address that deletes itself after 10 minutes - or keep it up to 30 days with a free account."
        )
      )
      |> assign(
        :og_url,
        if(locale == "en",
          do: "https://tempmailcentral.com/",
          else: "https://tempmailcentral.com/#{locale}"
        )
      )
      |> assign(
        :canonical_url,
        if(locale == "en",
          do: "https://tempmailcentral.com/",
          else: "https://tempmailcentral.com/#{locale}"
        )
      )
      |> assign(:og_locale, og_locale(locale))
      |> assign(:hreflang, build_hreflang(""))

    # A reconnect doesn't remount client hooks. Restore on every LiveView join.
    socket =
      if connected?(socket) do
        params = get_connect_params(socket)
        stored = params["stored_address"]
        rendered = params["rendered_address"]

        # On reconnect, prefer the address shown in this tab over another tab's.
        addresses =
          if params["_mounts"] in [nil, 0], do: [stored, rendered], else: [rendered, stored]

        restore_or_generate(socket, addresses)
      else
        generate_temp_email(socket)
      end

    {:ok, socket}
  end

  @impl true
  def handle_event("generate", params, socket) do
    domain = Map.get(params, "domain", "")

    if domain == "" or Enum.any?(socket.assigns.domains, &(&1.domain == domain)) do
      {:noreply, generate_temp_email(socket, domain)}
    else
      {:noreply, assign(socket, :error, "Choose an available domain.")}
    end
  end

  # Tabs still running the previous JS bundle push this hook event right after
  # joining. Restore that address if it is still live, otherwise keep the one
  # chosen on mount instead of crashing the view.
  def handle_event("restore_or_generate", params, socket) do
    case restore(socket, params["address"]) do
      {:ok, socket} -> {:noreply, socket}
      :error -> {:noreply, socket}
    end
  end

  def handle_event("switch", %{"address" => address}, socket) do
    with true <- Enum.any?(socket.assigns.recent, &(&1.address == address)),
         {:ok, socket} <- restore(socket, address) do
      {:noreply, socket}
    else
      _ -> {:noreply, assign(socket, :error, "That inbox is no longer available.")}
    end
  end

  def handle_event("load_images", _, socket) do
    {:noreply, assign(socket, :remote_images, true)}
  end

  def handle_event("refresh", _params, socket) do
    with address when is_binary(address) <- temp_address(socket),
         {:ok, emails} <- Mail.get_inbox(address) do
      {:noreply, assign(socket, emails: emails, error: nil)}
    else
      _ -> {:noreply, assign(socket, :error, "Could not refresh this inbox.")}
    end
  end

  def handle_event("extend", %{"duration" => duration}, socket) do
    with address when is_binary(address) <- temp_address(socket),
         {:ok, temp_email} <-
           Mail.extend_temp_email(address, duration, socket.assigns.current_user) do
      {:noreply,
       socket
       |> assign(:temp_email, temp_email)
       |> assign(:error, nil)
       |> assign(:ttl, temp_email["ttl"] || temp_email[:ttl])}
    else
      _ -> {:noreply, assign(socket, :error, "Failed to extend this address.")}
    end
  end

  def handle_event("save", _params, %{assigns: %{current_user: nil}} = socket) do
    {:noreply, push_navigate(socket, to: ~p"/users/log_in")}
  end

  def handle_event("save", _params, socket) do
    with address when is_binary(address) <- temp_address(socket),
         {:ok, _mailbox} <- Mail.promote_temp_email(socket.assigns.current_user, address) do
      {:noreply, push_navigate(socket, to: ~p"/dashboard/mailboxes")}
    else
      {:error, :reserved_prefix} ->
        {:noreply,
         assign(socket, :error, "That prefix is reserved and cannot be saved permanently.")}

      _ ->
        {:noreply, assign(socket, :error, "Failed to save this address as a mailbox.")}
    end
  end

  def handle_event("select", %{"id" => id}, socket) do
    email = Enum.find(socket.assigns.emails, &(&1["id"] == id))

    if email && temp_address(socket) do
      Mail.mark_temp_email_read(temp_address(socket), id)
    end

    {:noreply,
     assign(socket, selected_email: email && Map.put(email, "read", true), remote_images: false)}
  end

  def handle_event("back", _params, socket), do: {:noreply, assign(socket, :selected_email, nil)}

  def handle_event("delete", %{"id" => id}, socket) do
    address = temp_address(socket)
    if address, do: Mail.delete_temp_email(address, id)

    {:noreply,
     socket
     |> assign(:emails, Enum.reject(socket.assigns.emails, &(&1["id"] == id)))
     |> assign(:selected_email, nil)}
  end

  @impl true
  def handle_info({:tick, address}, socket) do
    now = System.system_time(:millisecond)
    socket = update(socket, :recent, &Enum.filter(&1, fn item -> item.expires > now end))

    cond do
      address != temp_address(socket) ->
        {:noreply, socket}

      socket.assigns.ttl > 1 ->
        {:noreply, assign(socket, ttl: socket.assigns.ttl - 1, tick_ref: tick(address))}

      true ->
        # Check for an extension in another tab before replacing this inbox.
        {:noreply, restore_or_generate(clear_inbox(socket), [address])}
    end
  end

  def handle_info({:temp_email_promoted, address}, socket) do
    if address == temp_address(socket) do
      {:noreply, generate_temp_email(clear_inbox(socket))}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:inbox_email, message}, socket) do
    if message["to"] == temp_address(socket) and socket.assigns.temp_email do
      {:noreply,
       socket
       |> update(:emails, &Enum.take(Enum.uniq_by([message | &1], fn m -> m["id"] end), 100))
       |> push_event("mail_received", %{id: message["id"]})}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:inbox_updated, messages}, socket) do
    # A queued notification from a previous subscription must not clear the new inbox.
    case messages do
      [] ->
        handle_event("refresh", %{}, socket)

      [first | _] ->
        if first["to"] == temp_address(socket),
          do: {:noreply, assign(socket, :emails, messages)},
          else: {:noreply, socket}
    end
  end

  defp tick(address), do: Process.send_after(self(), {:tick, address}, 1000)

  defp unsubscribe(socket) do
    if address = temp_address(socket),
      do: Phoenix.PubSub.unsubscribe(Tempmail.PubSub, Mail.inbox_topic(address))

    if ref = socket.assigns.tick_ref, do: Process.cancel_timer(ref)
  end

  defp clear_inbox(socket) do
    unsubscribe(socket)

    assign(socket,
      ttl: 0,
      temp_email: nil,
      expired: true,
      emails: [],
      selected_email: nil,
      tick_ref: nil
    )
  end

  defp restore_or_generate(socket, []), do: generate_temp_email(socket)

  defp restore_or_generate(socket, [address | rest]) do
    case restore(socket, address) do
      {:ok, updated} -> updated
      _ -> restore_or_generate(socket, rest)
    end
  end

  defp restore(socket, address) when is_binary(address) and address != "" do
    case Mail.get_temp_email(address) do
      {:ok, %{"ttl" => ttl} = email} when ttl > 0 -> activate(socket, email)
      _ -> :error
    end
  end

  defp restore(_socket, _address), do: :error

  defp activate(socket, email) do
    address = email[:address] || email["address"]
    ttl = email[:ttl] || email["ttl"]
    previous = temp_address(socket)

    recent =
      if previous && previous != address do
        [
          %{
            address: previous,
            expires: System.system_time(:millisecond) + socket.assigns.ttl * 1000
          }
          | socket.assigns.recent
        ]
      else
        socket.assigns.recent
      end

    if connected?(socket) and address != previous,
      do: Phoenix.PubSub.subscribe(Tempmail.PubSub, Mail.inbox_topic(address))

    case Mail.get_inbox(address) do
      {:ok, emails} ->
        if previous == address do
          if ref = socket.assigns.tick_ref, do: Process.cancel_timer(ref)
        else
          unsubscribe(socket)
        end

        {:ok,
         socket
         |> assign(
           temp_email: email,
           emails: emails,
           selected_email: nil,
           error: nil,
           expired: false,
           ttl: ttl,
           tick_ref: if(connected?(socket), do: tick(address)),
           recent: recent |> Enum.reject(&(&1.address == address)) |> Enum.take(5)
         )
         |> push_event("tempmail_created", %{address: address})}

      _ ->
        if address != previous,
          do: Phoenix.PubSub.unsubscribe(Tempmail.PubSub, Mail.inbox_topic(address))

        :error
    end
  end

  defp generate_temp_email(socket, domain \\ "") do
    with {:ok, email} <- Mail.create_temp_email(%{"domain" => domain}),
         {:ok, updated} <- activate(socket, email) do
      updated
    else
      _ -> assign(socket, :error, "We couldn’t create an address. Please try again.")
    end
  end

  defp temp_address(%{assigns: %{temp_email: nil}}), do: nil

  defp temp_address(%{assigns: %{temp_email: %{} = email}}),
    do: email[:address] || email["address"]

  defp temp_address(%{temp_email: nil}), do: nil
  defp temp_address(%{temp_email: %{} = email}), do: email[:address] || email["address"]

  defp format_ttl(seconds) do
    parts = [rem(div(seconds, 60), 60), rem(seconds, 60)]
    parts = if seconds >= 3600, do: [div(seconds, 3600) | parts], else: parts
    Enum.map_join(parts, ":", &String.pad_leading(Integer.to_string(&1), 2, "0"))
  end

  @base_url "https://tempmailcentral.com"
  @locales ~w(en es fr de pt zh ja ar ru hi ko it nl tr pl vi th id sv el)

  defp build_hreflang(path) do
    [{"x-default", "#{@base_url}#{if path == "", do: "/", else: path}"}] ++
      Enum.map(@locales, fn
        "en" -> {"en", "#{@base_url}#{if path == "", do: "/", else: path}"}
        loc -> {loc, "#{@base_url}/#{loc}#{path}"}
      end)
  end

  defp og_locale(locale) do
    Map.get(
      %{
        "en" => "en_US",
        "es" => "es_ES",
        "fr" => "fr_FR",
        "de" => "de_DE",
        "pt" => "pt_BR",
        "zh" => "zh_CN",
        "ja" => "ja_JP",
        "ar" => "ar_SA",
        "ru" => "ru_RU",
        "hi" => "hi_IN",
        "ko" => "ko_KR",
        "it" => "it_IT",
        "nl" => "nl_NL",
        "tr" => "tr_TR",
        "pl" => "pl_PL",
        "vi" => "vi_VN",
        "th" => "th_TH",
        "id" => "id_ID",
        "sv" => "sv_SE",
        "el" => "el_GR"
      },
      locale,
      "en_US"
    )
  end
end
