defmodule TempmailWeb.HomeLiveTest do
  use TempmailWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Tempmail.AccountsFixtures

  alias Tempmail.Mail

  test "opens an inbox without waiting for a browser event and receives live mail", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    address = current_address(view)
    deliver(address, "First delivery")
    assert has_element?(view, "button[phx-click=select]", "First delivery")

    view |> element("#new-address button[phx-click=generate]") |> render_click()
    next = current_address(view)
    refute next == address
    deliver(address, "Previous inbox")
    refute render(view) =~ "Previous inbox"
    deliver(next, "New inbox")
    assert has_element?(view, "button[phx-click=select]", "New inbox")
  end

  test "restores mail on reconnect and falls back to the initial address for stale storage", %{
    conn: conn
  } do
    {:ok, stored} = Mail.create_temp_email()
    {:ok, initial} = Mail.create_temp_email()
    deliver(stored.address, "Before reconnect")
    deliver(initial.address, "During page load")

    params = %{"stored_address" => stored.address, "rendered_address" => initial.address}
    {:ok, view, _} = live(put_connect_params(conn, params), ~p"/")
    assert current_address(view) == stored.address
    assert render(view) =~ "Before reconnect"

    stale = %{params | "stored_address" => "gone@example.test"}
    {:ok, view, _} = live(put_connect_params(conn, stale), ~p"/")
    assert current_address(view) == initial.address
    assert render(view) =~ "During page load"
  end

  test "expiry replaces the address and clears the open message", %{conn: conn} do
    {:ok, temp} = Mail.create_temp_email()
    {:ok, _} = Mail.refresh_temp_email(temp.address, 5)
    conn = put_connect_params(conn, %{"stored_address" => temp.address})
    {:ok, view, _} = live(conn, ~p"/")
    deliver(temp.address, "Expiring message")
    view |> element("button[phx-click=select]") |> render_click()
    assert has_element?(view, "button[phx-click=back]")

    {:ok, _} = Redix.command(Tempmail.Redis, ["DEL", "temp:#{temp.address}"])
    for _ <- 1..5, do: send(view.pid, {:tick, temp.address})
    next = current_address(view)
    refute next == temp.address
    refute render(view) =~ "Expiring message"
    deliver(next, "After expiry")
    assert render(view) =~ "After expiry"
  end

  test "saving an address in another tab keeps subsequent mail in My Mailboxes", %{conn: conn} do
    user = user_fixture()
    {:ok, domain} = Mail.create_domain(%{"domain" => "inbox.example.test", "is_active" => true})
    {:ok, temp} = Mail.create_temp_email(%{"domain" => domain.domain})
    conn = log_in_user(conn, user)
    {:ok, view, _} = live(put_connect_params(conn, %{"stored_address" => temp.address}), ~p"/")
    assert current_address(view) == temp.address
    {:ok, dashboard, _} = live(conn, ~p"/dashboard/temp")
    render_hook(dashboard, "restore_or_generate", %{"address" => temp.address})
    assert has_element?(dashboard, "#dashboard-temp-copy[data-copy='#{temp.address}']")
    deliver(temp.address, "Before save")
    assert {:ok, _} = Mail.promote_temp_email(user, temp.address)
    refute current_address(view) == temp.address
    refute render(view) =~ "Before save"
    assert has_element?(dashboard, "#dashboard-temp-copy")
    refute has_element?(dashboard, "#dashboard-temp-copy[data-copy='#{temp.address}']")

    {:ok, mailboxes, _} = live(conn, ~p"/dashboard/mailboxes")
    deliver(temp.address, "Permanent only")
    assert render(mailboxes) =~ "Permanent only"
    refute render(view) =~ "Permanent only"
    refute render(dashboard) =~ "Permanent only"
  end

  test "the new address dialog uses a random active domain without a picker", %{conn: conn} do
    {:ok, _} = Mail.create_domain(%{"domain" => "post.example", "is_active" => true})
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#new-address button[data-close]", "Cancel")
    refute has_element?(view, "#new-address select")
    refute has_element?(view, "#new-address [name=domain]")
    refute render(element(view, "#new-address")) =~ "post.example"

    first = current_address(view)
    render_click(view, "generate", %{"domain" => "ignored.example"})
    refute current_address(view) == first
    assert String.ends_with?(current_address(view), "@post.example")
  end

  test "switches back to an active address with its existing messages", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    first = current_address(view)
    deliver(first, "Old inbox")
    view |> element("#new-address button[phx-click=generate]") |> render_click()
    second = current_address(view)
    refute first == second
    refute render(view) =~ "Old inbox"
    view |> form("#switch-address", %{"address" => first}) |> render_change()
    assert current_address(view) == first
    assert render(view) =~ "Old inbox"
    deliver(second, "Other inbox")
    refute render(view) =~ "Other inbox"
  end

  test "copies codes and keeps external resources blocked per message", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    address = current_address(view)

    for code <- ["049051", "211990"] do
      assert {:ok, _} =
               Mail.add_email_to_inbox(address, %{
                 "subject" => "Sign in",
                 "html" =>
                   "<p>Your code is <b>#{code}</b></p><img src='https://images.example/pixel'>"
               })
    end

    assert has_element?(view, ".tm-code[data-copy='049051']")
    first = ".tm-row:first-child .tm-open"
    view |> element(first) |> render_click()
    assert has_element?(view, "iframe[sandbox][srcdoc*='Content-Security-Policy']")
    view |> element("[phx-click=load_images]") |> render_click()
    refute has_element?(view, "iframe[srcdoc*='Content-Security-Policy']")
    view |> element("[phx-click=back]") |> render_click()
    view |> element(".tm-row:last-child .tm-open") |> render_click()
    assert has_element?(view, "iframe[srcdoc*='Content-Security-Policy']")
  end

  test "only exact sender domains display a local logo", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    address = current_address(view)

    for sender <- ["notifications@GitHub.com", "notifications@github.com.example"] do
      assert {:ok, _} =
               Mail.add_email_to_inbox(address, %{"from" => sender, "subject" => "Update"})
    end

    assert has_element?(
             view,
             ".tm-avatar[data-mark=github] img[src='/images/senders/github.svg']"
           )

    assert has_element?(view, ".tm-avatar:not([data-mark])", "N")
    refute has_element?(view, ".tm-avatar img[src^=http]")
  end

  test "creating a mailbox from the New Mailbox form replaces the live temp address", %{
    conn: conn
  } do
    user = user_fixture()
    {:ok, domain} = Mail.create_domain(%{"domain" => "form.example.test", "is_active" => true})
    {:ok, temp} = Mail.create_temp_email(%{"domain" => domain.domain})
    conn = log_in_user(conn, user)
    {:ok, view, _} = live(put_connect_params(conn, %{"stored_address" => temp.address}), ~p"/")
    assert current_address(view) == temp.address
    deliver(temp.address, "Before form save")
    assert render(view) =~ "Before form save"

    # Same address claimed through create_user_mailbox (dashboard form / API),
    # not through "Save": the Redis temp inbox used to survive this.
    [prefix, _] = String.split(temp.address, "@")

    assert {:ok, mailbox} =
             Mail.create_user_mailbox(user, %{"prefix" => prefix, "domain" => domain.domain})

    assert mailbox.address == temp.address
    refute current_address(view) == temp.address
    refute render(view) =~ "Before form save"

    {:ok, mailboxes, _} = live(conn, ~p"/dashboard/mailboxes")
    assert render(mailboxes) =~ "Before form save"
    deliver(temp.address, "Permanent after form save")
    assert render(mailboxes) =~ "Permanent after form save"
    refute render(view) =~ "Permanent after form save"
  end

  test "tolerates the restore_or_generate hook event from an older JS bundle", %{conn: conn} do
    {:ok, other} = Mail.create_temp_email()
    {:ok, view, _} = live(conn, ~p"/")
    address = current_address(view)

    # Unknown address: keep what mount chose.
    render_hook(view, "restore_or_generate", %{"address" => "gone@example.test"})
    assert current_address(view) == address

    # Live address: switch to it, as the previous bundle expected.
    render_hook(view, "restore_or_generate", %{"address" => other.address})
    assert current_address(view) == other.address
    assert Process.alive?(view.pid)
  end

  defp current_address(view) do
    assert has_element?(view, "#copy-address")

    view
    |> element("#copy-address")
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.attribute("data-copy")
    |> List.first()
  end

  defp deliver(address, subject) do
    assert {:ok, _} =
             Mail.route_incoming_email(%{
               "to" => address,
               "from" => "from@example.test",
               "subject" => subject
             })
  end
end
