defmodule BeeleexWeb.LocaleTest do
  use BeeleexWeb.ConnCase

  import Mox
  import Phoenix.LiveViewTest

  alias BeeleexWeb.Gettext, as: Backend
  alias BeeleexWeb.Locale
  alias BeeleexWeb.Translations

  defmodule BillingOverrides do
    @moduledoc false
    use Gettext.Backend, otp_app: :beeleex, priv: "test/fixtures/billing_gettext"
  end

  setup :set_mox_global
  setup :verify_on_exit!

  test "preserves the session locale on first render, connection and reconnect", %{conn: conn} do
    stub(Beeleex.ApiMock, :get_companies, fn token, _opts ->
      assert token in ["fr-token", "en-token"]
      {:ok, %{companies: [], total: 0}}
    end)

    french = conn |> init_test_session(%{"locale" => "fr-FR", "bu_token" => "fr-token"})
    english = conn |> init_test_session(%{"locale" => "en", "bu_token" => "en-token"})
    french_html = get(french, "/companies")

    assert html_response(french_html, 200) =~ "Entreprises"
    assert html_response(french_html, 200) =~ ~s(<html lang="fr">)
    assert {:ok, french_view, html} = live(french_html)
    assert html =~ "Entreprises"

    assert {:ok, _english_view, html} = live(english, "/companies")
    assert html =~ "Companies"
    assert html =~ ~s(<html lang="en">)
    refute html =~ "Entreprises"
    assert render(french_view) =~ "Entreprises"
    assert {:ok, _, html} = live(french_html)
    assert html =~ "Entreprises"

    assert {:ok, _, html} =
             french_view
             |> element("a", "Nouvelle entreprise")
             |> render_click()
             |> follow_redirect(french, "/companies/new")

    assert html =~ "Nouveau profil de facturation"
  end

  test "carries forward a locale set by the HTTP process", %{conn: conn} do
    stub(Beeleex.ApiMock, :get_companies, fn _, _ -> {:ok, %{companies: [], total: 0}} end)

    response = Gettext.with_locale("fr", fn -> get(conn, "/companies") end)
    assert html_response(response, 200) =~ "Entreprises"
    assert {:ok, _, html} = live(response)
    assert html =~ "Entreprises"
  end

  test "host catalogs override individual messages and advertise additional locales", %{
    conn: conn
  } do
    put_config(:gettext_overrides, BillingOverrides)
    stub(Beeleex.ApiMock, :get_companies, fn _, _ -> {:ok, %{companies: [], total: 0}} end)

    french = init_test_session(conn, %{"locale" => "fr-CA"})
    assert {:ok, _, html} = live(french, "/companies")
    assert html =~ ~s(<html lang="fr-CA">)
    assert html =~ "Comptes professionnels"
    assert html =~ "Nouvelle entreprise"

    assert {:ok, form_view, _} = live(french, "/companies/new")

    html =
      form_view
      |> form("form", company: %{name: "", email: "wrong"})
      |> render_submit()

    assert html =~ "doit être renseigné"
    assert html =~ "n’a pas le bon format"

    spanish = init_test_session(conn, %{"locale" => "es"})
    assert {:ok, _, html} = live(spanish, "/companies")
    assert html =~ ~s(<html lang="es">)
    assert html =~ "Empresas"
    assert html =~ "New company"
  end

  test "overlays preserve interpolation and Gettext plural rules" do
    put_config(:gettext_overrides, BillingOverrides)
    Gettext.put_locale(Backend, "fr_CA")

    assert Translations.translate("default", "Page %{page} of %{count}", page: 2, count: 3) ==
             "2 / 3"

    assert Translations.plural("errors", "%{count} retry left", "%{count} retries left", 0, []) ==
             "Il reste 0 tentative"

    assert Translations.plural("errors", "%{count} retry left", "%{count} retries left", 2, []) ==
             "Il reste 2 tentatives"
  end

  test "resolves host preferences in order without overwriting the host backend" do
    put_config(:locale_resolver, {__MODULE__, :resolve_locale})
    put_config(:locale_session_key, :preferred_language)
    put_config(:default_locale, "fr")
    Gettext.put_locale(__MODULE__, "fr")

    assert mounted_locale(%{}, %{}) == "fr"

    Gettext.put_locale("en")
    assert mounted_locale(%{"locale" => "unknown"}, %{"preferred_language" => 123}) == "en"
    assert mounted_locale(%{"locale" => "fr-"}, %{"preferred_language" => "en"}) == "en"
    assert mounted_locale(%{}, %{"preferred_language" => "fr_FR"}) == "fr"
    assert mounted_locale(%{"locale" => "en"}, %{"preferred_language" => "fr"}) == "en"
    assert mounted_locale(%{"locale" => "host"}, %{"preferred_language" => "en"}) == "fr"
    assert Gettext.get_locale() == "en"
    assert Gettext.get_locale(__MODULE__) == "fr"
    assert Gettext.get_locale(Backend) == "fr"
  end

  def resolve_locale(%{"locale" => "host"}, _, _), do: Gettext.get_locale(__MODULE__)
  def resolve_locale(params, _, _), do: params["locale"]

  defp mounted_locale(params, session) do
    {:cont, socket} = Locale.on_mount(:default, params, session, %Phoenix.LiveView.Socket{})
    socket.assigns.beeleex_locale
  end

  defp put_config(key, value) do
    previous = Application.fetch_env(:beeleex, key)
    Application.put_env(:beeleex, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:beeleex, key, value)
        :error -> Application.delete_env(:beeleex, key)
      end
    end)
  end
end
