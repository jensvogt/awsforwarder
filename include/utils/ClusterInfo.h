//
// Created by jensv on 05/02/2026.
//

#ifndef AWSFORWARDER_CLUSTER_INFO_H
#define AWSFORWARDER_CLUSTER_INFO_H

// Qt include
#include <QString>

// Cluster info from AWS
struct ClusterInfo {
    QString endpoint;
    QString caData;
    QString bearerToken;
};

#endif //AWSFORWARDER_CLUSTER_INFO_H
