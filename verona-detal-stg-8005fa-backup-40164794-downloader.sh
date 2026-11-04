#!/bin/bash
bold=$(tput bold)
normal=$(tput sgr0)

declare -a backup_urls=('https://c66-managed-storage-eu-west-1.s3.eu-west-1.amazonaws.com/fdb7d9b10d4d6bbb90351c35d31724a8/backups/8005fa2d14b4a58d6f6f696c5c9c7206/postgresql/kzfiagoEXN/2026.06.09.02.57.46/postgresql.tar.gz?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIA6PAEIK5GZ4A5WIWY%2F20260609%2Feu-west-1%2Fs3%2Faws4_request&X-Amz-Date=20260609T172119Z&X-Amz-Expires=3600&X-Amz-SignedHeaders=host&X-Amz-Signature=cacf9d7f794f59c6082d0548def5b62107d3a13723325caf64cb3c2f859a21ab');
declare -a backup_files=(postgresql.tar.gz);

echo "${bold}This script will download backup with id 40164794 of stack Verona Detal (Stage) and prepare it to restore${normal}"
echo "${bold}This is a Postgresql backup containing ${#backup_urls[@]} part(s)${normal}"

echo "${bold}Do you want to start? Please enter number:${normal}"
select yn in "Yes" "No"; do
    case $yn in
        Yes )  break;;
        No ) exit;;
    esac
done

echo "${bold}Download started! ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
echo ""

counter=0
while [ $counter -lt ${#backup_urls[@]} ]
do
  echo "${bold}Downloading $PWD/${backup_files[counter]} ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
  echo ""
  set -e
  # using wget with "resume" functionality
  wget -c -O "${backup_files[counter]}" "${backup_urls[counter]}"
  # uncomment to use curl instead
  # curl -Ssf --retry 5 --retry-delay 0 -o "${backup_files[counter]}" "${backup_urls[counter]}"
  set +e
  echo ""
  counter=$(( $counter + 1 ))
done


if [ ${#backup_files[@]} -gt 1 ]
then
  echo "${bold}Concatenating multi parts together ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
  echo ""
  cat ${backup_files[@]} > c66_backup_40164794.tar
else
  mv  ${backup_files[0]} c66_backup_40164794.tar
fi

echo "${bold}Download is finished ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
echo "${bold}The download result is $PWD/c66_backup_40164794.tar${normal}"
echo ""

echo "${bold}Creating a temp folder to unzip the result $PWD/VtBwKMLlrQlPOSBfDuiN ${normal}"
echo ""
mkdir  VtBwKMLlrQlPOSBfDuiN

echo "${bold}Untaring the result into $PWD/VtBwKMLlrQlPOSBfDuiN ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
echo ""
tar -xvf c66_backup_40164794.tar -C VtBwKMLlrQlPOSBfDuiN

if [ -n "$(find VtBwKMLlrQlPOSBfDuiN '(' -name '*.sql' -o -name '*.sql.gz' ')' -type f)" ]
then
  find VtBwKMLlrQlPOSBfDuiN -type f -exec mv -i {} VtBwKMLlrQlPOSBfDuiN \;
  data_files=($(find VtBwKMLlrQlPOSBfDuiN '(' -name '*.sql' -o -name '*.sql.gz' ')' -type f -exec basename {} ';'))
  data_file=${data_files[0]}
  if [[ $data_file == *.gz ]]
  then
    echo "${bold}Unzipping the result ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
    echo ""
    gzip -d VtBwKMLlrQlPOSBfDuiN/$data_file
    data_file=${data_file%.gz}
  fi
  echo ""
  echo "${bold}Datafile is ready: $PWD/VtBwKMLlrQlPOSBfDuiN/$data_file ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
  echo "${bold}1. In order to be able to use the scripts below you need to set <DB Name> and <DB App Username> as environment variables. You can find the values in Cloud66 Dashboard Postgresql server detail page${normal}"
  echo "    export PG_DATABASE_NAME=<DB Name>"
  echo "    export PG_APP_USERNAME=<DB App Username>"
  echo "${bold}2. You need to clear old data from your database before restore.${normal}"
  echo "${bold}    2.1 To stop all the activities on your db you can use this command :${normal} sudo -u postgres psql -c \"SELECT pg_terminate_backend(pg_stat_activity.pid) FROM pg_stat_activity WHERE pg_stat_activity.datname = '\$PG_DATABASE_NAME' AND pg_stat_activity.pid <> pg_backend_pid();\""
  echo "${bold}    2.2 To drop the whole database you can use this command :${normal} sudo -u postgres psql -c \"DROP DATABASE IF EXISTS \$PG_DATABASE_NAME\""
  echo "${bold}    2.3 To create a new database you can use this command:${normal} sudo -u postgres psql -c \"CREATE DATABASE \$PG_DATABASE_NAME WITH encoding 'unicode'\" "
  echo "${bold}    2.4 if you are using postgis, you need to add its extensions after database creation. Use following commands to install postgis extensions ${normal}"
  echo "        sudo -u postgres psql -d \$PG_DATABASE_NAME -c \"CREATE EXTENSION postgis;\" "
  echo "        sudo -u postgres psql -d \$PG_DATABASE_NAME -c \"CREATE EXTENSION postgis_topology;\" "
  echo "        sudo -u postgres psql -d \$PG_DATABASE_NAME -c \"CREATE EXTENSION fuzzystrmatch;\" "
  echo "        sudo -u postgres psql -d \$PG_DATABASE_NAME -c \"CREATE EXTENSION postgis_tiger_geocoder;\" "
  echo "${bold}3. You can use following command to restore your db.${normal}"
  echo "psql -U \$PG_APP_USERNAME --no-password \$PG_DATABASE_NAME <  $PWD/VtBwKMLlrQlPOSBfDuiN/$data_file"
else
  backup_folders=($(find VtBwKMLlrQlPOSBfDuiN -name raw -type d))
  backup_folder=${backup_folders[0]}
  if [ -n "$backup_folder" ]
  then
    echo ""
    echo "${bold}Data folder is ready: $PWD/$backup_folder ($(date '+%d/%m/%Y %H:%M:%S'))${normal}"
    echo "${bold}Follow these steps to restore:${normal}"
    echo "${bold}1.Stop Postgresql service${normal}"
    echo "${bold}    If you are running on Ubuntu 12.04 or 14.04:${normal} (sudo -u postgres pg_ctl stop -D /usr/local/pgsql/data -m f -t 10 || true) && sudo stop postgresql"
    echo "${bold}    If you are running on Ubuntu 16.04 :${normal} sudo systemctl stop postgresql"
    echo "${bold}2.Delete Postgresql data directory :${normal} sudo rm -rf /usr/local/pgsql/data"
    echo "${bold}3.Create a blank Postgresql data directory :${normal} sudo mkdir -p /usr/local/pgsql/data"
    echo "${bold}4.Copy $PWD/$backup_folder to Postgresql data directory :${normal} sudo cp -a $PWD/$backup_folder/. /usr/local/pgsql/data/"
    echo "${bold}5.Fix the permission of Postgresql data directory :${normal} sudo chown -R postgres:postgres /usr/local/pgsql/data"
    echo "${bold}6.Fix the access right of Postgresql data directory :${normal} sudo chmod -R 0700 /usr/local/pgsql/data"
    echo "${bold}7.Start Postgresql service${normal}"
    echo "${bold}    If you are running on Ubuntu 12.04 :${normal} sudo /etc/init.d/postgresql start"
    echo "${bold}    If you are running on Ubuntu 14.04 :${normal} sudo service postgresql start"
    echo "${bold}    If you are running on Ubuntu 16.04 :${normal} sudo systemctl start  postgresql"
    echo "${bold}    If you are running on Ubuntu 18.04 :${normal} sudo systemctl start  postgresql"
  else
    echo ""
    echo "${bold}Couldn't find a postgresql compatible data folder in $PWD/VtBwKMLlrQlPOSBfDuiN${normal}"
  fi
  echo "For more information take a look at this page https://help.cloud66.com/rails/databases/database-backups"
fi



