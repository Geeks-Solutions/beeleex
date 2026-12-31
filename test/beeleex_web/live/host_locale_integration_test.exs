defmodule BeeleexWeb.HostLocaleIntegrationTest do
  use ExUnit.Case

  import Mox
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  defmodule HostGettext do
    @moduledoc false
    use Gettext.Backend, otp_app: :beeleex, priv: "test/fixtures/billing_gettext"
  end

  defmodule HostLayout do
    @moduledoc false
    use Phoenix.Component

    def root(assigns) do
      ~H"""
      <!DOCTYPE html>
      <html lang={@beeleex_locale}>
        <body>
          <aside id="host-user"><%= @current_user %></aside>
          <%= @inner_content %>
        </body>
      </html>
      """
    end
  end

  defmodule HostAuth do
    @moduledoc false

    def on_mount(:default, params, session, socket) do
      if user = session["user"] do
        apply_host_locale(session["locale_hook"], params["locale"])
        {:cont, Phoenix.Component.assign(socket, :current_user, user)}
      else
        {:halt, Phoenix.LiveView.redirect(socket, to: "/sign-in")}
      end
    end

    def resolve_locale(_params, %{"locale_hook" => "backend"}, _socket) do
      Gettext.get_locale(HostGettext)
    end

    def resolve_locale(_params, _session, _socket), do: nil

    defp apply_host_locale("backend", locale), do: Gettext.put_locale(HostGettext, locale)
    defp apply_host_locale("global", locale), do: Gettext.put_locale(locale)
    defp apply_host_locale(_hook, _locale), do: :ok
  end

  defmodule HostRouter do
    @moduledoc false
    use Phoenix.Router
    import Plug.Conn

    pipeline :billing_auth do
      plug :authenticate_billing_user
    end

    use Beeleex.Routes,
      live: true,
      scope: "/billing",
      live_scope: "/:locale/companies-admin",
      live_pipe_through: [:billing_auth],
      on_mount: [HostAuth],
      root_layout: {HostLayout, :root},
      api_module: Beeleex.ApiMock

    defp authenticate_billing_user(conn, _opts) do
      if get_session(conn, "user"),
        do: conn,
        else: conn |> send_resp(401, "Unauthorized") |> halt()
    end
  end

  defmodule HostEndpoint do
    @moduledoc false
    use Phoenix.Endpoint, otp_app: :beeleex

    @session_options [store: :cookie, key: "_host_session", signing_salt: "host-session"]
    socket "/live", Phoenix.LiveView.Socket,
      websocket: [connect_info: [session: @session_options]]

    plug Plug.Session, @session_options
    plug HostRouter
  end

  @endpoint HostEndpoint
  @french "/fr-CA/companies-admin/companies"
  @english "/en/companies-admin/companies"

  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    start_supervised!(HostEndpoint)

    company = %Beeleex.Company{id: 1, name: "Acme", solvency_status: "solvent"}

    invoice = %Beeleex.Invoice{
      id: 42,
      invoice_reference: "FR-42",
      accounting_data_status: "DRAFT"
    }

    stub(Beeleex.ApiMock, :get_companies, fn "billing-token", _ ->
      {:ok, %{companies: [company], total: 25}}
    end)

    stub(Beeleex.ApiMock, :get_company, fn "billing-token", "1" -> {:ok, company} end)
    stub(Beeleex.ApiMock, :get_invoice, fn "billing-token", "42" -> {:ok, invoice} end)

    stub(Beeleex.ApiMock, :get_invoices, fn "billing-token", _ ->
      {:ok, %{invoices: [invoice], total: 1}}
    end)

    stub(Beeleex.ApiMock, :get_payment_methods, fn "billing-token", _ ->
      {:ok, %{payment_methods: [], total: 0}}
    end)

    {:ok,
     conn: init_test_session(build_conn(), %{"user" => "Alex", "bu_token" => "billing-token"})}
  end

  test "an authenticated French session keeps its paths through patches, links and redirects", %{
    conn: conn
  } do
    conn = Plug.Conn.put_session(conn, "locale", "fr_CA")
    response = get(conn, @french)
    html = html_response(response, 200)
    assert html =~ ~s(<html lang="fr">)
    assert html =~ ~s(<aside id="host-user">Alex</aside>)
    assert {:ok, view, _} = live(response)
    assert {:ok, _, _} = live(response)

    assert view |> form("form", %{"q" => "Acme"}) |> render_submit() =~ "Acme"
    assert_patched(view, @french <> "?q=Acme")
    assert view |> element("nav a", "Suivant") |> render_click() =~ "Page 2 sur 2"
    assert_patched(view, @french <> "?page=2&q=Acme")

    assert {:ok, company_view, _} = open_link(view, conn, @french <> "/1")
    assert {:ok, invoice_view, html} = open_link(company_view, conn, @french <> "/1/invoices/42")
    assert html =~ "Facture FR-42"

    assert {:ok, company_view, _} = open_link(invoice_view, conn, @french <> "/1")
    assert {:ok, edit_view, html} = open_link(company_view, conn, @french <> "/1/edit")
    assert html =~ "Modifier l’entreprise"

    expect(Beeleex.ApiMock, :update_company, fn "billing-token", 1, _ ->
      {:ok, %Beeleex.Company{id: 1, name: "Acme"}}
    end)

    edit_view
    |> form("form", company: %{name: "Acme", email: "billing@acme.test"})
    |> render_submit()

    assert_redirect(edit_view, @french <> "/1")
  end

  test "host hooks support locale changes by remount and preserve the API scope", %{conn: conn} do
    previous = Application.fetch_env(:beeleex, :locale_resolver)
    Application.put_env(:beeleex, :locale_resolver, {HostAuth, :resolve_locale})

    on_exit(fn ->
      case previous do
        {:ok, resolver} -> Application.put_env(:beeleex, :locale_resolver, resolver)
        :error -> Application.delete_env(:beeleex, :locale_resolver)
      end
    end)

    for mode <- ["global", "backend"] do
      host = Plug.Conn.put_session(conn, "locale_hook", mode)
      response = Gettext.with_locale("en", fn -> get(host, @french) end)
      assert {:ok, french_view, html} = live(response)
      assert html =~ "Entreprises"
      assert {:ok, _, html} = live_redirect(french_view, to: @english)
      assert html =~ "Companies"

      response = Gettext.with_locale("fr", fn -> get(host, @english) end)
      assert html_response(response, 200) =~ ~s(<html lang="en">)
    end

    assert {:ok, _, html} = live(conn, @english)
    assert html =~ "Companies"
    assert response(get(build_conn(), @french), 401) == "Unauthorized"

    assert %{plug: BeeleexWeb.BeeleexController, plug_opts: :verify_token} =
             Phoenix.Router.route_info(
               HostRouter,
               "POST",
               "/billing/verify_token",
               "www.example.com"
             )

    assert :error =
             Phoenix.Router.route_info(
               HostRouter,
               "POST",
               "/fr-CA/companies-admin/verify_token",
               "www.example.com"
             )
  end

  defp open_link(view, conn, path) do
    view |> element(~s(a[href="#{path}"])) |> render_click() |> follow_redirect(conn, path)
  end
end
