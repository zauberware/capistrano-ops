# frozen_string_literal: true

require_relative 'postgres_helper'
namespace :pg do
  include PostgresHelper

  desc 'restore the latest postgres dump (or DUMP_FILE=<file>) into the database'
  task :restore do
    if Rails.env.production? && ENV['DISABLE_DATABASE_ENVIRONMENT_CHECK'] != '1'
      abort 'restore: refusing to overwrite the production database (set DISABLE_DATABASE_ENVIRONMENT_CHECK=1 to proceed)'
    end

    exit(1) unless restore_database(configs, ENV.fetch('DUMP_FILE', nil))
  end
end
