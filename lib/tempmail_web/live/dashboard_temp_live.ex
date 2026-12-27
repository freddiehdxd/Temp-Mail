defmodule TempmailWeb.DashboardTempLive do
  use TempmailWeb, :live_view

  import TempmailWeb.InboxComponents
  alias Tempmail.Mail

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Temp Emails")
     |> assign(:locale, Map.get(params, "locale", "en"))
     |> assign(:domains, Mail.list_active_domains())
     |> assign(:sessions, Mail.list_temp_email_sessions(socket.assigns.current_user))
     |> assign(:temp_email, nil)
     |> assign(:emails, [])
     |> assign(:remote_images, false)
     |> assign(:selected_email, nil)
     |> assign(:ttl, 0)
     |> assign(:tick_ref, nil)
     |> assign(:error, nil)}
  end

  @impl true
  def handle_event("restore_or_generate", %{"address" => address}, socket)
      when is_binary(address) and address != "" do
    case Mail.get_temp_email(address) do
      {:ok, temp_email} ->
        Phoenix.PubSub.subscribe(Tempmail.PubSub, Mail.inbox_topic(address))
        {:ok, emails} = Mail.get_inbox(address)

        if ref = socket.assigns[:tick_ref], do: Process.cancel_timer(ref)
        ttl = temp_email["ttl"] || 0
        tick_ref = if ttl > 0, do: Process.send_after(self(), :tick, 1_000)

        {:noreply,
         socket
         |> assign(:temp_email, temp_email)
         |> assign(:emails, emails)
         |> assign(:selected_email, nil)
         |> assign(:ttl, ttl)
         |> assign(:tick_ref, tick_ref)
         |> assign(:error, nil)}

      _ ->
        {:noreply, generate_temp_email(socket)}
    end
  end

  def handle_event("restore_or_generate", _params, socket) do
    {:noreply, generate_temp_email(socket)}
  end

  def handle_event("generate", params, socket) do
    {:noreply, generate_temp_email(socket, Map.get(params, "domain", ""))}
  end

  def handle_event("refresh", _params, socket) do
    with address when is_binary(address) <- temp_address(socket),
         {:ok, emails} <- Mail.get_inbox(address) do
      {:noreply, assign(socket, :emails, emails)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("extend", %{"duration" => duration}, socket) do
    with address when is_binary(address) <- temp_address(socket),
         {:ok, temp_email} <-
           Mail.extend_temp_email(address, duration, socket.assigns.current_user) do
      {:noreply,
       socket
       |> assign(:temp_email, temp_email)
       |> assign(:ttl, temp_email["ttl"] || temp_email[:ttl])
       |> assign(:sessions, Mail.list_temp_email_sessions(socket.assigns.current_user))}
    else
      _ -> {:noreply, assign(socket, :error, "Failed to extend this address.")}
    end
  end

  def handle_event("save", _params, socket) do
    with address when is_binary(address) <- temp_address(socket),
         {:ok, _mailbox} <- Mail.promote_temp_email(socket.assigns.current_user, address) do
      {:noreply,
       push_navigate(socket, to: dashboard_path(socket.assigns.locale, "/dashboard/mailboxes"))}
    else
      {:error, :reserved_prefix} ->
        {:noreply,
         assign(socket, :error, "That prefix is reserved and cannot be saved permanently.")}

      _ ->
        {:noreply, assign(socket, :error, "Failed to save this address as a mailbox.")}
    end
  end

  def handle_event("load_images", _, socket), do: {:noreply, assign(socket, :remote_images, true)}

  def handle_event("select", %{"id" => id}, socket) do
    email = Enum.find(socket.assigns.emails, &(&1["id"] == id))
    if email && temp_address(socket), do: Mail.mark_temp_email_read(temp_address(socket), id)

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
  def handle_info(:tick, %{assigns: %{ttl: ttl}} = socket) when ttl > 1 do
    tick_ref = Process.send_after(self(), :tick, 1_000)
    {:noreply, socket |> assign(:ttl, ttl - 1) |> assign(:tick_ref, tick_ref)}
  end

  def handle_info(:tick, socket) do
    {:noreply, clear_inbox(socket)}
  end

  def handle_info({:temp_email_promoted, address}, socket) do
    if address == temp_address(socket) do
      {:noreply, generate_temp_email(clear_inbox(socket))}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:inbox_email, message}, socket) do
    if message["to"] == temp_address(socket),
      do: {:noreply, assign(socket, :emails, [message | socket.assigns.emails])},
      else: {:noreply, socket}
  end

  def handle_info({:inbox_updated, messages}, socket) do
    case messages do
      [] ->
        handle_event("refresh", %{}, socket)

      [first | _] ->
        if first["to"] == temp_address(socket),
          do: {:noreply, assign(socket, :emails, messages)},
          else: {:noreply, socket}
    end
  end

  defp clear_inbox(socket) do
    if address = temp_address(socket),
      do: Phoenix.PubSub.unsubscribe(Tempmail.PubSub, Mail.inbox_topic(address))

    if ref = socket.assigns.tick_ref, do: Process.cancel_timer(ref)
    assign(socket, ttl: 0, temp_email: nil, emails: [], selected_email: nil, tick_ref: nil)
  end

  defp generate_temp_email(socket, domain \\ "") do
    case Mail.create_temp_email(%{"domain" => domain}) do
      {:ok, temp_email} ->
        socket = clear_inbox(socket)
        address = temp_email[:address] || temp_email["address"]
        Mail.extend_temp_email(address, Mail.default_ttl(), socket.assigns.current_user)

        if connected?(socket),
          do: Phoenix.PubSub.subscribe(Tempmail.PubSub, Mail.inbox_topic(address))

        tick_ref = Process.send_after(self(), :tick, 1_000)

        socket
        |> push_event("tempmail_created", %{address: address})
        |> assign(:temp_email, temp_email)
        |> assign(:emails, [])
        |> assign(:selected_email, nil)
        |> assign(:ttl, temp_email[:ttl] || temp_email["ttl"])
        |> assign(:tick_ref, tick_ref)
        |> assign(:sessions, Mail.list_temp_email_sessions(socket.assigns.current_user))
        |> assign(:error, nil)

      _ ->
        assign(
          socket,
          :error,
          "Failed to generate email address. Check Redis and domain configuration."
        )
    end
  end

  defp temp_address(%{assigns: %{temp_email: email}}), do: temp_address(email)
  defp temp_address(nil), do: nil
  defp temp_address(email), do: email[:address] || email["address"]

  defp format_ttl(seconds) do
    minutes = div(seconds || 0, 60)
    secs = rem(seconds || 0, 60)
    "#{minutes}:#{String.pad_leading(Integer.to_string(secs), 2, "0")}"
  end

  defp dashboard_path("en", href), do: href
  defp dashboard_path(nil, href), do: href
  defp dashboard_path(locale, href), do: "/#{locale}#{href}"
end
