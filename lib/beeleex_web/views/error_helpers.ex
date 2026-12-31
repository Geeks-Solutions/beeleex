defmodule BeeleexWeb.ErrorHelpers do
  @moduledoc """
  Presentation messages for form validation and billing API failures.
  """

  use Gettext, backend: BeeleexWeb.Gettext

  alias BeeleexWeb.Gettext, as: Backend

  @billing_errors %{
    list_companies: dgettext_noop("errors", "Could not load companies."),
    load_company: dgettext_noop("errors", "Could not load the company."),
    create_company: dgettext_noop("errors", "Could not create the company."),
    update_company: dgettext_noop("errors", "Could not update the company."),
    delete_company: dgettext_noop("errors", "Could not delete the company."),
    link_project: dgettext_noop("errors", "Could not link the project."),
    unlink_project: dgettext_noop("errors", "Could not unlink the project."),
    list_invoices: dgettext_noop("errors", "Could not load invoices."),
    load_invoice: dgettext_noop("errors", "Could not load the invoice."),
    list_payment_methods: dgettext_noop("errors", "Could not load payment methods."),
    card_setup: dgettext_noop("errors", "Could not start card setup."),
    update_payment_method: dgettext_noop("errors", "Could not update the payment method.")
  }

  @doc """
  Translates an Ecto validation error, or returns an already formatted message.
  """
  def translate_error({msg, opts}) do
    case opts[:count] do
      count when is_integer(count) -> Gettext.dngettext(Backend, "errors", msg, msg, count, opts)
      _ -> Gettext.dgettext(Backend, "errors", msg, opts)
    end
  end

  def translate_error(msg) when is_binary(msg), do: msg

  @doc "Returns an operation-specific user-facing message without exposing API details."
  def billing_error(:load_invoice, "no_match"), do: dgettext("errors", "Invoice not found.")
  def billing_error(:list_invoices, "no_match"), do: dgettext("errors", "No invoices found.")

  def billing_error(operation, _reason) do
    Gettext.dgettext(Backend, "errors", Map.fetch!(@billing_errors, operation))
  end
end
