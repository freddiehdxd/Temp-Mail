defmodule Tempmail.MailTempMailboxTest do
  @moduledoc """
  A temporary address that gets saved as a permanent mailbox must stop being a
  temporary inbox: otherwise incoming mail is routed to Postgres while the home
  page keeps showing the empty Redis inbox.
  """
  use Tempmail.DataCase, async: true

  import Tempmail.AccountsFixtures

  alias Tempmail.Mail

  setup do
    # Redis is shared, so use a unique domain per test and clean up any keys.
    domain = "absorb#{System.unique_integer([:positive])}.test"
    {:ok, _} = Mail.create_domain(%{"domain" => domain, "is_active" => true})
    {:ok, temp} = Mail.create_temp_email(%{"domain" => domain})
    address = temp.address

    on_exit(fn ->
      Redix.command(Tempmail.Redis, ["DEL", "temp:#{address}", "inbox:#{address}"])
    end)

    %{user: user_fixture(), address: address, domain: domain}
  end

  test "creating a mailbox for a live temp address absorbs its inbox and drops the Redis keys",
       %{user: user, address: address} do
    {:ok, _} =
      Mail.add_email_to_inbox(address, %{
        "from" => "sender@example.com",
        "subject" => "Hello before saving"
      })

    assert {:ok, mailbox} = Mail.create_user_mailbox(user, %{"address" => address})
    assert mailbox.address == address

    assert {:ok, 0} = Redix.command(Tempmail.Redis, ["EXISTS", "temp:#{address}"])
    assert {:ok, 0} = Redix.command(Tempmail.Redis, ["EXISTS", "inbox:#{address}"])
    assert {:error, :not_found} = Mail.get_temp_email(address)

    assert [email] = Mail.list_user_emails(user)
    assert email.subject == "Hello before saving"
    assert email.mailbox_id == mailbox.id

    assert [session] = Mail.list_temp_email_sessions(user)
    assert session.address == address
    assert session.is_permanent
  end

  test "creating a mailbox by prefix on the same domain also absorbs the temp inbox",
       %{user: user, address: address, domain: domain} do
    [prefix, ^domain] = String.split(address, "@")

    # The broadcast skips the caller, so listen from another process like a
    # LiveView tab would.
    parent = self()

    tab =
      Task.async(fn ->
        Phoenix.PubSub.subscribe(Tempmail.PubSub, Mail.inbox_topic(address))
        send(parent, :subscribed)

        receive do
          {:temp_email_promoted, ^address} -> :replaced
        after
          1_000 -> :timeout
        end
      end)

    assert_receive :subscribed

    assert {:ok, mailbox} =
             Mail.create_user_mailbox(user, %{"prefix" => prefix, "domain" => domain})

    assert mailbox.address == address
    assert {:ok, 0} = Redix.command(Tempmail.Redis, ["EXISTS", "temp:#{address}"])
    assert Task.await(tab) == :replaced
  end

  test "get_temp_email hides an address that is already a saved mailbox even with a stale key",
       %{user: user, address: address} do
    assert {:ok, _mailbox} = Mail.create_user_mailbox(user, %{"address" => address})

    # Simulate the stale state that existed in production.
    {:ok, "OK"} =
      Redix.command(Tempmail.Redis, [
        "SETEX",
        "temp:#{address}",
        60,
        Jason.encode!(%{"address" => address, "ttl" => 60})
      ])

    assert Mail.user_mailbox_address?(address)
    assert {:error, :not_found} = Mail.get_temp_email(address)
    assert {:error, :not_found} = Mail.refresh_temp_email(address)
    assert {:error, :not_found} = Mail.add_email_to_inbox(address, %{"from" => "x@example.com"})
  end

  test "incoming mail for a saved address is stored persistently", %{
    user: user,
    address: address
  } do
    assert {:ok, _mailbox} = Mail.create_user_mailbox(user, %{"address" => address})

    assert {:ok, %Tempmail.Mail.UserEmail{} = email} =
             Mail.route_incoming_email(%{
               "to" => address,
               "from" => "a@example.com",
               "subject" => "Hi"
             })

    assert email.subject == "Hi"
    assert [%{id: id}] = Mail.list_user_emails(user)
    assert id == email.id
  end

  test "promote_temp_email still moves the inbox and marks the session permanent",
       %{user: user, address: address} do
    {:ok, _} =
      Mail.add_email_to_inbox(address, %{"from" => "s@example.com", "subject" => "Keep me"})

    assert {:ok, mailbox} = Mail.promote_temp_email(user, address)
    assert mailbox.address == address
    assert {:error, :not_found} = Mail.get_temp_email(address)
    assert [%{subject: "Keep me"}] = Mail.list_user_emails(user)
    assert [%{is_permanent: true}] = Mail.list_temp_email_sessions(user)

    # Saving twice fails cleanly instead of raising.
    assert {:error, _} = Mail.promote_temp_email(user, address)
  end
end
