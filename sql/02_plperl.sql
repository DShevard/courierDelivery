CREATE EXTENSION IF NOT EXISTS plperl;

CREATE OR REPLACE FUNCTION dsh_07_phone_digits_plperl_rz(
    p_phone TEXT
)
RETURNS TEXT
LANGUAGE plperl
IMMUTABLE
STRICT
AS $$
    my ($phone) = @_;
    $phone =~ s/\D//g;
    return $phone;
$$;
