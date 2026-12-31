defmodule BeeleexWeb.GettextTest do
  use ExUnit.Case, async: true

  alias BeeleexWeb.Gettext, as: Backend

  test "ships the French UI and validation domains" do
    Gettext.put_locale(Backend, "fr")

    assert Gettext.gettext(Backend, "Page %{page} of %{count}", page: 2, count: 3) ==
             "Page 2 sur 3"

    assert Gettext.dgettext(Backend, "errors", "can't be blank") == "ne peut pas être vide"
  end

  test "falls back to the source message if a translation is missing" do
    Gettext.put_locale(Backend, "fr")

    assert Gettext.gettext(Backend, "Message without a catalog entry") ==
             "Message without a catalog entry"
  end
end
